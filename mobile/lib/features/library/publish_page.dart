import 'dart:io' show File;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/keys.dart';
import '../../core/loading.dart';
import '../../core/storage/database.dart';
import '../../core/text.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../downloads/download_widgets.dart';
import '../downloads/downloads.dart';
import '../lists/list_sheets.dart';
import 'cut_page.dart';
import 'files.dart';
import 'lyrics_editor.dart';
import 'manage.dart';
import 'models.dart';
import 'outbox.dart';
import 'repository.dart';
import 'work_widgets.dart';

typedef _Lyrics = ({
  String text,
  String language,
  String translation,
  String translationLanguage,
});

/// Une version du chant : un autre enregistrement, une autre partition complète.
class _Edition {
  _Edition({this.id, this.label});

  /// Vide tant que Django ne l'a pas créée.
  String? id;

  /// Vide : la première version d'un nouveau chant.
  String? label;

  String get name => label ?? 'Arrangement original';
}

/// Un contenu préparé : un audio, une partition ou des paroles.
class _Item {
  _Item(this.kind, this.edition);

  final String kind;
  _Edition edition;

  /// Change avec le contenu : une clé ne sert qu'à un seul envoi.
  String key = newKey();
  Voice voice = Voice.main.first;
  List<PickedFile> files = const [];

  /// L'audio et sa coupe, pour la reprendre.
  ChosenSound? sound;
  _Lyrics? lyrics;

  /// Il est arrivé : on ne le renvoie plus.
  bool done = false;

  int get size => files.fold(0, (sum, file) => sum + file.size);

  String get name => switch (kind) {
    'AUDIO' => 'Audio ${voice.name}',
    'SCORE' => 'Partition ${voice.name}',
    _ => 'Paroles',
  };

  String get details => kind == 'LYRICS'
      ? lyrics!.text.split('\n').first
      : [
          files.length == 1 ? files.first.name : '${files.length} fichiers',
          formatSize(size),
        ].join(' · ');
}

/// Ajoute un chant en trois temps : le chant, ses contenus, la vérification.
/// Avec `work`, ajoute des contenus à un chant connu.
class PublishPage extends ConsumerStatefulWidget {
  const PublishPage({super.key, this.work, this.newVersion = false});

  final String? work;

  /// Demande tout de suite le nom d'une autre version complète.
  final bool newVersion;

  @override
  ConsumerState<PublishPage> createState() => _PublishPageState();
}

class _PublishPageState extends ConsumerState<PublishPage> with FormSending {
  final _title = TextEditingController();
  final _author = TextEditingController();
  final _composer = TextEditingController();
  CategoryRow? _category;

  late int _step = _first;
  final _items = <_Item>[];

  /// Le chant complété, ou celui que le premier envoi vient de créer.
  late String? _work = widget.work;

  /// Les versions du chant, connues ou à créer, et celle qu'on montre.
  late var _editions = widget.work == null ? [_Edition()] : <_Edition>[];
  _Edition? _shown;

  /// Chants au titre proche, écartés par la personne.
  List<String> _others = const [];
  bool _allowed = false;

  /// Le chant ressemble à un autre : un administrateur décidera.
  bool _unsure = false;

  _Item? _sending;
  double _sent = 0;

  /// Un chant connu n'a pas de fiche à remplir.
  int get _first => widget.work == null ? 0 : 1;
  bool get _started => _items.any((item) => item.done);

  late bool _askName = widget.newVersion;

  @override
  void dispose() {
    for (final field in [_title, _author, _composer]) {
      field.dispose();
    }
    super.dispose();
  }

  void _show(int step) => setState(() {
    _step = step;
    error = null;
    // Le titre peut changer : la question se posera à nouveau.
    if (step == 0) {
      _work = null;
      _forgetEditions();
      _unsure = false;
      _others = const [];
    }
  });

  /// Le chant va peut-être changer : ses versions sont oubliées, sauf ce qui est
  /// déjà préparé.
  void _forgetEditions() {
    for (final (index, edition) in [..._editions].indexed) {
      if (edition.id == null) continue;
      edition.id = null;
      if (index == 0) {
        edition.label = null;
      } else if (!_items.any((item) => item.edition == edition)) {
        _editions.remove(edition);
      }
    }
    _shown = null;
  }

  Future<void> _back() async {
    if (busy) return;
    // Une fois le chant créé, sa fiche ne se refait plus ici.
    if (_step > (_started ? 1 : _first)) return _show(_step - 1);
    final typed = [_title, _author, _composer].any((f) => f.text.isNotEmpty);
    if (typed || _items.isNotEmpty) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Quitter sans publier ?', style: title(21)),
          content: Text(
            _started
                ? 'Ce qui est déjà envoyé reste publié. Le reste sera perdu.'
                : 'Ce que tu as préparé sera perdu.',
            style: body(14.5, 400, AppColors.textSoft),
          ),
          actions: [
            LinkButton('Continuer', () => Navigator.pop(context, false)),
            LinkButton('Quitter', () => Navigator.pop(context, true)),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    goBack(context, '/library');
  }

  // Le chant

  Future<void> _identify() async {
    final name = _title.text.trim();
    if (name.isEmpty) {
      refuse({'title': 'À remplir.'});
      return;
    }
    List<Map<String, dynamic>>? found;
    await submit(() async {
      try {
        final answer = await ref.read(apiProvider).get(
          'contributions/similar/',
          {'title': name},
        );
        found = (answer as List).cast();
      } on ApiException catch (refused) {
        if (!refused.isOffline) rethrow;
        // Django reposera la question à l'envoi, avec tous les chants.
        found = await ref.read(libraryProvider).similar(name);
      }
    });
    final songs = found;
    if (songs == null || !mounted) return;
    SimilarAnswer? answer = (work: null, unsure: false);
    if (songs.isNotEmpty) {
      answer = await askSimilar(context, songs);
      if (answer == null || !mounted) return;
    }
    _work = answer.work;
    _unsure = answer.unsure;
    _others = [for (final song in songs) song['work'] as String];
    _show(1);
  }

  List<Widget> _sheet() {
    final categories = ref.watch(categoriesProvider).value;
    return [
      for (final (name, label, field) in [
        ('title', 'Titre', _title),
        ('author', 'Auteur (facultatif)', _author),
        ('composer', 'Compositeur (facultatif)', _composer),
      ]) ...[
        AppField(
          label,
          field,
          capitalization: TextCapitalization.sentences,
          error: fieldError(name),
        ),
        const SizedBox(height: 14),
      ],
      SelectField<CategoryRow>(
        'Catégorie (facultative)',
        value: _category,
        options: categories,
        textOf: (category) => category.label,
        noneLabel: 'Aucune',
        error: fieldError('category'),
        onChanged: (category) => setState(() => _category = category),
      ),
      const SizedBox(height: 22),
      AppButton('Continuer', busy: busy, onPressed: _identify),
    ];
  }

  // Ses contenus

  /// Les versions connues du chant, puis celles qu'on lui ajoute.
  List<_Edition> _editionsOf(WorkDetail? work) {
    if (work != null && !_started) {
      final first = _editions.where((e) => e.id == null && e.label == null);
      // Ce qui était prêt pour un nouveau chant va dans la première version.
      for (final edition in [...first]) {
        edition
          ..id = work.versions.first.id
          ..label = work.versions.first.label;
      }
      final known = {for (final edition in _editions) edition.id};
      _editions = [
        for (final edition in _editions)
          if (edition.id != null) edition,
        for (final version in work.versions)
          if (!known.contains(version.id))
            _Edition(id: version.id, label: version.label),
        for (final edition in _editions)
          if (edition.id == null) edition,
      ];
    }
    return _editions;
  }

  Version? _versionOf(WorkDetail? work, _Edition edition) => edition.id == null
      ? null
      : work?.versions.where((v) => v.id == edition.id).firstOrNull;

  /// Donne un nom à une version, nouvelle si `edition` est vide.
  Future<void> _nameEdition([_Edition? edition]) async {
    final name = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _EditionSheet(edition?.name ?? '', {
        for (final other in _editions)
          if (other != edition) normalize(other.name),
      }),
    );
    if (name == null || !mounted) return;
    setState(() {
      if (edition != null) {
        edition.label = name;
      } else {
        _editions.add(_shown = _Edition(label: name));
      }
    });
  }

  /// Le chant a déjà ce contenu : il se remplace depuis « Modifier le chant ».
  bool _taken(Version? version, _Item item) =>
      version != null &&
      !item.done &&
      !_started &&
      (item.kind == 'LYRICS'
          ? version.lyrics != null
          : version.find(item.kind, item.voice.code) != null);

  /// « Version 2 », puis 3, 4… : le premier numéro libre.
  _Edition _nextEdition() {
    final used = {for (final edition in _editions) normalize(edition.name)};
    var number = _editions.length + 1;
    while (used.contains(normalize('Version $number'))) {
      number++;
    }
    return _Edition(label: 'Version $number');
  }

  Future<void> _editFile(_Item item, WorkDetail? work) async {
    final used = {
      for (final edition in _editions)
        edition: {
          for (final resource
              in _versionOf(work, edition)?.resources ?? const <Resource>[])
            if (resource.kind == item.kind) resource.voice,
          for (final other in _items)
            if (other != item &&
                other.kind == item.kind &&
                other.edition == edition)
              other.voice.code,
        },
    };
    final chosen = await showModalBottomSheet<_FileChoice>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FileSheet(item, used, _nextEdition()),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      item
        ..voice = chosen.voice
        ..edition = chosen.edition
        ..files = chosen.files
        ..sound = chosen.sound
        ..key = newKey();
      if (!_editions.contains(item.edition)) _editions.add(item.edition);
      _shown = item.edition;
      if (!_items.contains(item)) _items.add(item);
    });
  }

  Future<void> _editLyrics(_Item item) async {
    final before = item.lyrics;
    final languages = (
      text: TextEditingController(text: before?.language),
      translation: TextEditingController(text: before?.translationLanguage),
    );
    await editLyrics(
      context,
      title: 'Paroles',
      song: _name,
      text: before?.text ?? '',
      translation: before?.translation ?? '',
      languages: languages,
      actions: [
        (
          label: 'Valider',
          done: null,
          save: (text, translation) async => setState(() {
            item
              ..lyrics = (
                text: text,
                language: languages.text.text.trim(),
                translation: translation,
                translationLanguage: translation.isEmpty
                    ? ''
                    : languages.translation.text.trim(),
              )
              ..key = newKey();
            if (!_items.contains(item)) _items.add(item);
          }),
        ),
      ],
    );
  }

  String get _name => _work == null || _unsure
      ? _title.text.trim()
      : ref.read(workProvider(_work!)).value?.title ?? _title.text.trim();

  List<Widget> _contents(WorkDetail? work) {
    final editions = _editionsOf(work);
    // Un chant connu est encore en lecture : ses versions arrivent.
    if (editions.isEmpty) return const [SoundLoader()];
    if (_askName) {
      _askName = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _nameEdition();
      });
    }
    final edition = editions.contains(_shown) ? _shown! : editions.first;
    final items = _items.where((item) => item.edition == edition);
    final version = _versionOf(work, edition);
    final files = ref.watch(deviceProvider).canStore;
    final hasLyrics =
        version?.lyrics != null || items.any((item) => item.kind == 'LYRICS');
    void open(_Item item) =>
        item.kind == 'LYRICS' ? _editLyrics(item) : _editFile(item, work);
    return [
      if (editions.length > 1) ...[
        Text('Version', style: body(13, 600, AppColors.textSoft)),
        const SizedBox(height: 8),
        ChoiceStrip([
          for (final other in editions)
            ChoiceButton(
              other.name,
              other == edition,
              () => setState(() => _shown = other),
            ),
        ]),
        if (edition.id == null && !_started)
          Row(
            children: [
              LinkButton('Renommer', () => _nameEdition(edition)),
              const SizedBox(width: 14),
              LinkButton(
                'Retirer cette version',
                () => setState(() {
                  _editions.remove(edition);
                  _items.removeWhere((item) => item.edition == edition);
                }),
              ),
            ],
          ),
        const SizedBox(height: 14),
      ],
      for (final item in items)
        _ItemLine(
          item,
          key: ObjectKey(item),
          problem: _taken(version, item) ? 'Déjà dans ce chant' : null,
          onTap: item.done ? null : () => open(item),
          onRemove: item.done
              ? null
              : () => setState(() => _items.remove(item)),
        ),
      if (items.isNotEmpty) const SizedBox(height: 14),
      for (final (icon, label, kind) in [
        if (files) ('audio', 'Ajouter un audio', 'AUDIO'),
        if (files) ('sheet', 'Ajouter une partition', 'SCORE'),
        if (!hasLyrics) ('text', 'Ajouter des paroles', 'LYRICS'),
      ]) ...[
        AppButton(
          label,
          icon: icon,
          secondary: true,
          onPressed: () => open(_Item(kind, edition)),
        ),
        const SizedBox(height: 10),
      ],
      if (!files)
        const InfoPanel(
          'Les audios et les partitions s’ajoutent depuis le téléphone.',
        ),
      const SizedBox(height: 14),
      AppButton(
        'Ajouter une autre version',
        icon: 'plus',
        secondary: true,
        onPressed: _nameEdition,
      ),
      const SizedBox(height: 6),
      Text(
        'Pour un autre enregistrement ou une autre partition complète.',
        textAlign: TextAlign.center,
        style: body(13, 400, AppColors.textSoft),
      ),
      const SizedBox(height: 18),
      AppButton(
        'Continuer',
        onPressed:
            _items.every((item) => item.done) ||
                _items.any(
                  (item) => _taken(_versionOf(work, item.edition), item),
                )
            ? null
            : () => _show(2),
      ),
    ];
  }

  // Vérifier et publier

  /// Ce qui reste à envoyer, tel que Django l'attend.
  WaitingSong _draft(List<_Item> items, {bool sure = false}) => WaitingSong(
    id: newKey(),
    title: _name,
    work: _work,
    unsure: _unsure,
    sheet: {
      'title': _title.text.trim(),
      'author': _author.text.trim(),
      'composer': _composer.text.trim(),
      'category': ?_category?.id,
      for (final (index, song) in _others.indexed)
        'distinct_from[$index]': song,
    },
    places: [for (final e in _editions) (id: e.id, label: e.label)],
    items: [
      for (final item in items)
        WaitingItem(
          key: item.key,
          name: item.name,
          place: _editions.indexOf(item.edition),
          files: item.files,
          sure: sure,
          fields: {
            'kind': item.kind,
            if (item.lyrics case final lyrics?) ...{
              'text': lyrics.text,
              'language': lyrics.language,
              'translation': lyrics.translation,
              'translation_language': lyrics.translationLanguage,
            } else if (item.voice.code != 'FULL')
              'voice': item.voice.code,
          },
        ),
    ],
  );

  Future<void> _send(_Item item, {bool sure = false}) async {
    final draft = _draft([item], sure: sure);
    final sent = await sendItem(
      ref.read(apiProvider),
      draft,
      draft.items.single,
      onSent: (part) {
        if (mounted) setState(() => _sent = part);
      },
    );
    _work = sent.work;
    item.edition.id = sent.places[draft.items.single.place].id;
    item.done = true;
  }

  List<_Item> get _left => [
    for (final edition in _editions)
      ..._items.where((item) => !item.done && item.edition == edition),
  ];

  /// Un gros fichier attendrait longtemps un serveur absent : on l'appelle
  /// d'abord.
  Future<void> _checkNetwork(CatalogueController catalogue) async {
    if (ref.read(networkProvider).value == Network.none) {
      throw ApiException.offline;
    }
    if (_left.every((item) => item.files.isEmpty)) return;
    try {
      await catalogue.refresh();
    } on ApiException catch (refused) {
      if (refused.isOffline) rethrow;
    }
  }

  /// Sans réseau, tout reste sur le téléphone et partira plus tard.
  Future<void> _keep() async {
    await ref.read(outboxProvider.notifier).keep(_draft(_left));
    if (!mounted) return;
    showMessage(context, keptMessage);
    goBack(context, widget.work == null ? '/library' : '/song/$_work');
  }

  void _publish() => submit(() async {
    final catalogue = ref.read(catalogueProvider.notifier);
    try {
      await _checkNetwork(catalogue);
      if (!mounted) return;
      for (final item in _left) {
        setState(() {
          _sending = item;
          _sent = 0;
        });
        try {
          await _send(item);
        } on ApiException catch (found) {
          if (found.code != 'similar_found' || !mounted) rethrow;
          final lyrics = item.kind == 'LYRICS';
          if (!await confirmSame(context, found, lyrics: lyrics)) return;
          await _send(item, sure: true);
        }
        if (!mounted) return;
      }
    } on ApiException catch (refused) {
      if (mounted && refused.isOffline) return await _keep();
      const sheet = {'title', 'author', 'composer', 'category'};
      if (mounted && _work == null && refused.fields.keys.any(sheet.contains)) {
        _show(0);
      }
      rethrow;
    } finally {
      if (_started) await reloadSongs(catalogue);
      if (mounted) setState(() => _sending = null);
    }
    if (!mounted) return;
    if (_unsure) {
      showMessage(context, 'Envoyé. Un administrateur va vérifier.');
      goBack(context, '/library');
      return;
    }
    showMessage(
      context,
      widget.work == null ? 'Chant publié.' : 'Contenu ajouté.',
    );
    if (widget.work == null) {
      context.pushReplacement('/song/$_work');
    } else {
      goBack(context, '/song/$_work');
    }
  });

  List<Widget> _review(WorkDetail? work) {
    final left = _items.where((item) => !item.done);
    final filled = _editions.where(
      (edition) => _items.any((item) => item.edition == edition),
    );
    final size = left.fold(0, (sum, item) => sum + item.size);
    final mobile = ref.watch(networkProvider).value == Network.mobile;
    final by = [
      _author.text,
      _composer.text,
    ].map((name) => name.trim()).where((name) => name.isNotEmpty).firstOrNull;
    final problem = error?.fields.values.firstOrNull ?? error?.message;
    return [
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_name, style: title(23)),
            const SizedBox(height: 4),
            Text(
              [
                work?.byline ?? by ?? 'Auteur inconnu',
                ?(work == null ? _category?.label : work.category),
              ].join(' · '),
              style: body(14, 500, AppColors.textSoft),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      for (final edition in filled) ...[
        if (_editions.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(edition.name, style: body(14, 700, AppColors.honey)),
          ),
        for (final item in _items)
          if (item.edition == edition)
            _ItemLine(
              item,
              key: ObjectKey(item),
              sent: item == _sending ? _sent : null,
            ),
      ],
      if (size > 0) ...[
        const SizedBox(height: 14),
        Text(
          'Taille à envoyer : ${formatSize(size)}'
          '${mobile ? ', avec tes données mobiles' : ''}',
          style: body(14.5, 600, AppColors.honey),
        ),
      ],
      const SizedBox(height: 14),
      MergeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: busy ? null : () => setState(() => _allowed = !_allowed),
          child: Row(
            children: [
              Checkbox(
                value: _allowed,
                onChanged: busy
                    ? null
                    : (value) => setState(() => _allowed = value!),
              ),
              Expanded(
                child: Text(
                  'J’ai le droit de partager ce chant',
                  style: body(15.5, 500),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 14),
      if (problem != null) ...[ErrorPanel(problem), const SizedBox(height: 14)],
      AppButton(
        error == null ? 'Publier' : 'Réessayer',
        busy: busy,
        onPressed: _allowed ? _publish : null,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    // Un chant à vérifier n'est pas encore dans la bibliothèque.
    final work = _work == null || _unsure
        ? null
        : ref.watch(workProvider(_work!)).value;
    final name = const ['Le chant', 'Les contenus', 'Vérifier'][_step];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: AppPage(
        key: ValueKey(_step),
        children: [
          BackHeader(
            widget.work == null ? 'Ajouter un chant' : 'Ajouter un contenu',
            subtitle: 'Étape ${_step + 1 - _first} sur ${3 - _first} · $name',
            onBack: _back,
          ),
          const SizedBox(height: 18),
          if (_step == 1 && _name.isNotEmpty) ...[
            Text(_name, style: title(23)),
            const SizedBox(height: 14),
          ],
          if (_step == 0 && error != null && error!.fields.isEmpty) ...[
            ErrorPanel(error!.message),
            const SizedBox(height: 14),
          ],
          ...switch (_step) {
            0 => _sheet(),
            1 => _contents(work),
            _ => _review(work),
          },
        ],
      ),
    );
  }
}

class _ItemLine extends StatelessWidget {
  const _ItemLine(
    this.item, {
    super.key,
    this.problem,
    this.sent,
    this.onTap,
    this.onRemove,
  });

  final _Item item;
  final String? problem;

  /// Part envoyée, quand c'est son tour.
  final double? sent;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        spacing: 13,
        children: [
          AppIcon(switch (item.kind) {
            'AUDIO' => 'audio',
            'SCORE' => 'sheet',
            _ => 'text',
          }, color: AppColors.honey),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(item.name, style: body(15.5, 600)),
                if (sent case final sent?)
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Bar(sent, height: 6),
                  )
                else
                  Text(
                    problem ?? (item.done ? 'Envoyé' : item.details),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: body(
                      13,
                      400,
                      problem == null ? AppColors.textSoft : AppColors.error,
                    ),
                  ),
              ],
            ),
          ),
          if (item.done)
            const AppIcon('check', color: AppColors.kept)
          else if (onRemove != null)
            RoundButton(
              'trash',
              'Retirer ${item.name}',
              onRemove!,
              color: AppColors.error,
              iconSize: 20,
            ),
        ],
      ),
    ),
  );
}

/// Le chant à compléter, ou rien pour un nouveau ; `unsure` : quelqu'un d'autre
/// décidera.
typedef SimilarAnswer = ({String? work, bool unsure});

Future<SimilarAnswer?> askSimilar(
  BuildContext context,
  List<Map<String, dynamic>> songs,
) => showModalBottomSheet<SimilarAnswer>(
  context: context,
  backgroundColor: AppColors.surface,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _SimilarSheet(songs),
);

class _SimilarSheet extends ConsumerStatefulWidget {
  const _SimilarSheet(this.songs);

  final List<Map<String, dynamic>> songs;

  @override
  ConsumerState<_SimilarSheet> createState() => _SimilarSheetState();
}

class _SimilarSheetState extends ConsumerState<_SimilarSheet> {
  SimilarAnswer? _choice;

  Widget _row(String text, String? details, SimilarAnswer choice) => ChoiceRow(
    text,
    details,
    _choice == choice,
    () => setState(() => _choice = choice),
  );

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Ce chant existe peut-être déjà', style: title(22)),
          const SizedBox(height: 10),
          for (final song in widget.songs)
            _row(
              'Compléter « ${song['title']} »',
              ref.watch(workProvider(song['work'] as String)).value?.byline,
              (work: song['work'] as String, unsure: false),
            ),
          _row('C’est un autre chant', 'Créer un nouveau chant', (
            work: null,
            unsure: false,
          )),
          _row(
            'Je ne suis pas sûr',
            'Un administrateur vérifiera avant la publication',
            (work: null, unsure: true),
          ),
          const SizedBox(height: 14),
          AppButton(
            'Valider',
            onPressed: _choice == null
                ? null
                : () => Navigator.pop(context, _choice),
          ),
        ],
      ),
    ),
  );
}

/// Le nom d'une version, différent des autres versions du chant.
class _EditionSheet extends StatefulWidget {
  const _EditionSheet(this.name, this.used);

  final String name;
  final Set<String> used;

  @override
  State<_EditionSheet> createState() => _EditionSheetState();
}

class _EditionSheetState extends State<_EditionSheet> {
  late final _name = TextEditingController(text: widget.name);
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final problem = name.isEmpty
        ? 'À remplir.'
        : widget.used.contains(normalize(name))
        ? 'Cette version existe déjà.'
        : name.length > 120
        ? '120 lettres au plus.'
        : null;
    if (problem != null) return setState(() => _problem = problem);
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Autre version', style: title(22)),
          const SizedBox(height: 14),
          AppField(
            'Nom de la version',
            _name,
            placeholder: 'Version lente, concert de Noël…',
            capitalization: TextCapitalization.sentences,
            error: _problem,
          ),
          const SizedBox(height: 18),
          AppButton('Valider', onPressed: _save),
        ],
      ),
    ),
  );
}

typedef _FileChoice = ({
  Voice voice,
  _Edition edition,
  List<PickedFile> files,
  ChosenSound? sound,
});

/// La voix, la version et les fichiers d'un audio ou d'une partition.
class _FileSheet extends ConsumerStatefulWidget {
  const _FileSheet(this.item, this.used, this.next);

  final _Item item;

  /// Pour chaque version du chant, les voix qui ont déjà ce genre de contenu.
  final Map<_Edition, Set<String>> used;

  /// La version à créer si aucune autre ne convient.
  final _Edition next;

  @override
  ConsumerState<_FileSheet> createState() => _FileSheetState();
}

class _FileSheetState extends ConsumerState<_FileSheet> {
  static const _most = 50;

  late Voice _voice = widget.item.voice;

  /// La version choisie à la main.
  _Edition? _picked;
  late List<PickedFile> _files = widget.item.files;
  late ChosenSound? _sound = widget.item.sound;
  bool _reading = false;
  String? _problem;

  bool get _audio => widget.item.kind == 'AUDIO';

  /// Les versions où cette voix manque encore, puis une nouvelle.
  List<_Edition> get _free => [
    for (final MapEntry(key: edition, value: voices) in widget.used.entries)
      if (!voices.contains(_voice.code)) edition,
    widget.next,
  ];

  _Edition get _edition {
    final free = _free;
    for (final wanted in [_picked, widget.item.edition]) {
      if (free.contains(wanted)) return wanted!;
    }
    return free.first;
  }

  void _choose(ChosenSound sound) => setState(() {
    _sound = sound;
    _files = [sound.file];
    _problem = null;
  });

  Future<void> _pick() async {
    setState(() => _reading = true);
    try {
      if (_audio) {
        final sound = await pickSound(context, ref);
        if (sound != null && mounted) _choose(sound);
        return;
      }
      final files = await pickContent(ref, audio: false);
      if (files.isEmpty || !mounted) return;
      final all = [..._files, ...files];
      setState(() {
        _problem = all.length > _most ? '$_most fichiers au plus.' : null;
        if (_problem == null) _files = all;
      });
    } on ApiException catch (refused) {
      if (mounted) setState(() => _problem = refused.message);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final voices = ref.watch(voicesProvider);
    final edition = _edition;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_audio ? 'Audio' : 'Partition', style: title(22)),
              const SizedBox(height: 14),
              if (_problem ?? (voices.hasError ? '${voices.error}' : null)
                  case final problem?) ...[
                ErrorPanel(
                  problem,
                  onRetry: voices.hasError
                      ? () => ref.invalidate(voicesProvider)
                      : null,
                ),
                const SizedBox(height: 14),
              ],
              SelectField<Voice>(
                'Voix',
                value: voices.value
                    ?.where((voice) => voice.code == _voice.code)
                    .firstOrNull,
                options: voices.value,
                textOf: (voice) => voice.name,
                placeholder: _voice.name,
                hint: 'Complet : pour tout le chœur.',
                onChanged: (voice) => setState(() => _voice = voice!),
              ),
              const SizedBox(height: 14),
              SelectField<_Edition>(
                'Version',
                value: edition,
                options: _free,
                textOf: (edition) => edition == widget.next
                    ? '${edition.name} (nouvelle)'
                    : edition.name,
                hint: widget.used[widget.item.edition]!.contains(_voice.code)
                    ? '${widget.item.edition.name} : ${_voice.name} existe déjà.'
                    : null,
                onChanged: (edition) => setState(() => _picked = edition),
              ),
              const SizedBox(height: 14),
              AppButton(
                _audio
                    ? _files.isEmpty
                          ? 'Choisir un audio'
                          : 'Choisir un autre audio'
                    : _files.isEmpty
                    ? 'Choisir un PDF ou des photos'
                    : 'Ajouter des pages',
                icon: _audio ? 'audio' : 'sheet',
                secondary: true,
                busy: _reading,
                onPressed: _pick,
              ),
              const SizedBox(height: 8),
              if (_files.isEmpty)
                Text(
                  _audio
                      ? 'MP3, M4A, WAV ou vidéo MP4. 50 Mo de son maximum.'
                      : 'PDF de 20 Mo ou photos de 10 Mo maximum.',
                  style: body(13.5, 400, AppColors.textSoft),
                )
              else if (_sound case final sound?)
                SoundChoice(sound, _reading ? null : _choose)
              else
                ..._pages(),
              const SizedBox(height: 18),
              AppButton(
                'Valider',
                onPressed:
                    _files.isEmpty || _reading || (_sound?.tooHeavy ?? false)
                    ? null
                    : () => Navigator.pop(context, (
                        voice: _voice,
                        edition: edition,
                        files: _files,
                        sound: _sound,
                      )),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _pages() => [
    if (_files.length > 1)
      Text(
        'Fais glisser pour changer l’ordre.',
        style: body(13.5, 400, AppColors.textSoft),
      ),
    ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      itemCount: _files.length,
      onReorderItem: (from, to) => setState(() {
        final files = [..._files];
        files.insert(to, files.removeAt(from));
        _files = files;
      }),
      itemBuilder: (_, index) => _PageLine(
        _files[index],
        index,
        () => setState(() => _files = [..._files]..removeAt(index)),
        key: ValueKey(_files[index].path),
      ),
    ),
  ];
}

class _PageLine extends StatelessWidget {
  const _PageLine(this.file, this.index, this.onRemove, {super.key});

  final PickedFile file;
  final int index;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: Semantics(
              label: 'Déplacer ${file.name}',
              child: const SizedBox.square(
                dimension: 44,
                child: Center(
                  child: AppIcon('grip', color: AppColors.textSoft),
                ),
              ),
            ),
          ),
          SizedBox.square(
            dimension: 48,
            child: isPdf(file)
                ? const Center(child: AppIcon('sheet', color: AppColors.honey))
                : ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(file.path),
                      fit: BoxFit.cover,
                      cacheWidth: 144,
                      errorBuilder: (_, _, _) => const Center(
                        child: AppIcon('sheet', color: AppColors.honey),
                      ),
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: body(14.5, 600),
                ),
                Text(
                  formatSize(file.size),
                  style: body(13, 400, AppColors.textSoft),
                ),
              ],
            ),
          ),
          RoundButton(
            'trash',
            'Retirer ${file.name}',
            onRemove,
            color: AppColors.error,
            iconSize: 20,
          ),
        ],
      ),
    ),
  );
}
