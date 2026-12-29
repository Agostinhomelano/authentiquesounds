import 'dart:io' show File;
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/storage/database.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../downloads/download_widgets.dart';
import '../downloads/downloads.dart';
import '../lists/list_sheets.dart';
import 'files.dart';
import 'lyrics_editor.dart';
import 'manage.dart';
import 'models.dart';
import 'repository.dart';

/// Un numéro unique (UUID v4) : Django reconnaît un contenu déjà reçu.
String _newKey() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = bytes[6] & 0x0f | 0x40;
  bytes[8] = bytes[8] & 0x3f | 0x80;
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
  return [
    for (final (from, to) in const [(0, 4), (4, 6), (6, 8), (8, 10), (10, 16)])
      hex.sublist(from, to).join(),
  ].join('-');
}

typedef _Lyrics = ({
  String text,
  String language,
  String translation,
  String translationLanguage,
});

/// Un contenu préparé : un audio, une partition ou des paroles.
class _Item {
  _Item(this.kind);

  final String kind;

  /// Change avec le contenu : une clé ne sert qu'à un seul envoi.
  String key = _newKey();
  Voice voice = Voice.main.first;
  List<PickedFile> files = const [];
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
  const PublishPage({super.key, this.work});

  final String? work;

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
  String? _version;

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
      _work = _version = null;
      _unsure = false;
      _others = const [];
    }
  });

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
      final answer = await ref.read(apiProvider).get('contributions/similar/', {
        'title': name,
      });
      found = (answer as List).cast();
    });
    final songs = found;
    if (songs == null || !mounted) return;
    _Answer? answer = (work: null, unsure: false);
    if (songs.isNotEmpty) {
      answer = await showModalBottomSheet<_Answer>(
        context: context,
        backgroundColor: AppColors.surface,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _SimilarSheet(songs),
      );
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

  Version? _versionOf(WorkDetail? work) =>
      work?.versions.where((v) => v.id == _version).firstOrNull ??
      work?.versions.firstOrNull;

  /// Le chant a déjà ce contenu : il se remplace depuis « Modifier le chant ».
  bool _taken(Version? version, _Item item) =>
      version != null &&
      !item.done &&
      !_started &&
      (item.kind == 'LYRICS'
          ? version.lyrics != null
          : version.find(item.kind, item.voice.code) != null);

  Future<void> _editFile(_Item item, Version? version) async {
    final used = {
      if (version != null)
        for (final resource in version.resources)
          if (resource.kind == item.kind) resource.voice,
      for (final other in _items)
        if (other != item && other.kind == item.kind) other.voice.code,
    };
    final chosen = await showModalBottomSheet<(Voice, List<PickedFile>)>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _FileSheet(item, used),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      item
        ..voice = chosen.$1
        ..files = chosen.$2
        ..key = _newKey();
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
              ..key = _newKey();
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
    final version = _versionOf(work);
    final files = ref.watch(deviceProvider).canStore;
    final hasLyrics =
        version?.lyrics != null || _items.any((item) => item.kind == 'LYRICS');
    void open(_Item item) =>
        item.kind == 'LYRICS' ? _editLyrics(item) : _editFile(item, version);
    return [
      if (!_started && work != null && work.versions.length > 1) ...[
        SelectField<Version>(
          'Version',
          value: version,
          options: work.versions,
          textOf: (version) => version.label,
          onChanged: (choice) => setState(() => _version = choice?.id),
        ),
        const SizedBox(height: 18),
      ],
      for (final item in _items)
        _ItemLine(
          item,
          key: ObjectKey(item),
          problem: _taken(version, item) ? 'Déjà dans ce chant' : null,
          onTap: item.done ? null : () => open(item),
          onRemove: item.done
              ? null
              : () => setState(() => _items.remove(item)),
        ),
      if (_items.isNotEmpty) const SizedBox(height: 14),
      for (final (icon, label, kind) in [
        if (files) ('audio', 'Ajouter un audio', 'AUDIO'),
        if (files) ('sheet', 'Ajouter une partition', 'SCORE'),
        if (!hasLyrics) ('text', 'Ajouter des paroles', 'LYRICS'),
      ]) ...[
        AppButton(
          label,
          icon: icon,
          secondary: true,
          onPressed: () => open(_Item(kind)),
        ),
        const SizedBox(height: 10),
      ],
      if (!files)
        const InfoPanel(
          'Les audios et les partitions s’ajoutent depuis le téléphone.',
        ),
      const SizedBox(height: 12),
      AppButton(
        'Continuer',
        onPressed:
            _items.every((item) => item.done) ||
                _items.any((item) => _taken(version, item))
            ? null
            : () {
                // Toujours la version vue à l'écran.
                _version = version?.id;
                _show(2);
              },
      ),
    ];
  }

  // Vérifier et publier

  Future<void> _send(_Item item, {bool sure = false}) async {
    final lyrics = item.lyrics;
    final answer =
        await ref
                .read(apiProvider)
                .uploadFiles(
                  'contributions/',
                  item.files,
                  method: 'POST',
                  headers: {'Idempotency-Key': item.key},
                  fields: {
                    'kind': item.kind,
                    'rights': 'true',
                    if (_unsure)
                      'similar_choice': 'UNSURE'
                    else if (sure)
                      'similar_choice': 'DISTINCT',
                    if (_work case final work?) ...{
                      'work': work,
                      'version': ?_version,
                    } else ...{
                      'title': _title.text.trim(),
                      'author': _author.text.trim(),
                      'composer': _composer.text.trim(),
                      'category': ?_category?.id,
                      for (final (index, song) in _others.indexed)
                        'distinct_from[$index]': song,
                    },
                    if (lyrics != null) ...{
                      'text': lyrics.text,
                      'language': lyrics.language,
                      'translation': lyrics.translation,
                      'translation_language': lyrics.translationLanguage,
                    } else if (item.voice.code != 'FULL')
                      'voice': item.voice.code,
                  },
                  onSent: (part) {
                    if (mounted) setState(() => _sent = part);
                  },
                )
            as Map<String, dynamic>;
    _work = answer['work'] as String;
    item.done = true;
  }

  void _publish() => submit(() async {
    final catalogue = ref.read(catalogueProvider.notifier);
    try {
      for (final item in [..._items.where((item) => !item.done)]) {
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
      for (final item in _items)
        _ItemLine(
          item,
          key: ObjectKey(item),
          sent: item == _sending ? _sent : null,
        ),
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

/// « Ce chant existe déjà ? » Rend le chant à compléter, ou rien si c'en est
/// un autre.
/// Le chant à compléter, ou rien pour un nouveau ; `unsure` : quelqu'un d'autre
/// décidera.
typedef _Answer = ({String? work, bool unsure});

class _SimilarSheet extends ConsumerStatefulWidget {
  const _SimilarSheet(this.songs);

  final List<Map<String, dynamic>> songs;

  @override
  ConsumerState<_SimilarSheet> createState() => _SimilarSheetState();
}

class _SimilarSheetState extends ConsumerState<_SimilarSheet> {
  _Answer? _choice;

  Widget _row(String text, String? details, _Answer choice) => ChoiceRow(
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

/// La voix et les fichiers d'un audio ou d'une partition.
class _FileSheet extends ConsumerStatefulWidget {
  const _FileSheet(this.item, this.used);

  final _Item item;

  /// Voix qui ont déjà ce genre de contenu.
  final Set<String> used;

  @override
  ConsumerState<_FileSheet> createState() => _FileSheetState();
}

class _FileSheetState extends ConsumerState<_FileSheet> {
  static const _most = 50;

  late Voice? _voice = widget.used.contains(widget.item.voice.code)
      ? null
      : widget.item.voice;
  late List<PickedFile> _files = widget.item.files;
  String? _problem;

  bool get _audio => widget.item.kind == 'AUDIO';

  Future<void> _pick() async {
    try {
      final files = await pickContent(ref, audio: _audio);
      if (files.isEmpty || !mounted) return;
      final all = _audio ? files : [..._files, ...files];
      setState(() {
        _problem = all.length > _most ? '$_most fichiers au plus.' : null;
        if (_problem == null) _files = all;
      });
    } on ApiException catch (refused) {
      if (mounted) setState(() => _problem = refused.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final voices = ref.watch(voicesProvider);
    final free = voices.value
        ?.where((voice) => !widget.used.contains(voice.code))
        .toList();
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
                value: free?.where((v) => v.code == _voice?.code).firstOrNull,
                options: free,
                textOf: (voice) => voice.name,
                placeholder: _voice?.name ?? 'Choisir',
                hint: 'Complet : pour tout le chœur.',
                onChanged: (voice) => setState(() => _voice = voice),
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
                onPressed: _pick,
              ),
              const SizedBox(height: 8),
              if (_files.isEmpty)
                Text(
                  _audio
                      ? 'MP3, M4A ou WAV, 50 Mo maximum.'
                      : 'PDF de 20 Mo ou photos de 10 Mo maximum.',
                  style: body(13.5, 400, AppColors.textSoft),
                )
              else if (_audio)
                Text(
                  '${_files.first.name} · ${formatSize(_files.first.size)}',
                  style: body(14, 500, AppColors.textSoft),
                )
              else
                ..._pages(),
              const SizedBox(height: 18),
              AppButton(
                'Valider',
                onPressed: _voice == null || _files.isEmpty
                    ? null
                    : () => Navigator.pop(context, (_voice!, _files)),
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
