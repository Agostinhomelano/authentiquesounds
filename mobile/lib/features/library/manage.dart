import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/storage/database.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/session.dart';
import '../downloads/download_widgets.dart';
import '../downloads/downloads.dart';
import '../player/player.dart';
import 'cut_page.dart';
import 'files.dart';
import 'models.dart';
import 'repository.dart';

/// Ce que ce membre peut changer dans un chant. Django le revérifie à chaque
/// action.
typedef Rights = ({bool work, Set<String> resources});

const _nothing = (work: false, resources: <String>{});

final rightsProvider = FutureProvider.autoDispose.family<Rights, String>((
  ref,
  id,
) async {
  ref.watch(catalogueProvider);
  final able = ref.watch(
    sessionProvider.select((s) => s.member?.canPublish ?? false),
  );
  if (!able) return _nothing;
  final json =
      await ref.watch(apiProvider).get('works/$id/edit/')
          as Map<String, dynamic>;
  return (
    work: json['work'] as bool,
    resources: {...(json['resources'] as List).cast<String>()},
  );
});

/// Toutes les voix possibles, divisions comprises.
final voicesProvider = FutureProvider.autoDispose((ref) async {
  final (api, db) = (ref.watch(apiProvider), ref.watch(databaseProvider));
  List rows;
  try {
    rows = await api.get('voices/') as List;
    await db.keepSheet('voices', jsonEncode(rows));
  } on ApiException catch (refused) {
    if (!refused.isOffline) rethrow;
    // Sans réseau : celles de la dernière fois, sinon les voix de base.
    final kept = await db.readSheet('voices');
    if (kept == null) return Voice.main;
    rows = jsonDecode(kept) as List;
  }
  return [
    Voice.main.first,
    for (final row in rows.cast<Map<String, dynamic>>())
      Voice(
        row['code'] as String,
        row['label'] as String,
        row['position'] as int,
        family: row['parent'] as String?,
      ),
  ];
});

Future<bool> _confirm(BuildContext context, String question) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(question, style: title(21)),
        content: Text(
          'Plus personne ne le verra. Un administrateur pourra le restaurer.',
          style: body(14.5, 400, AppColors.textSoft),
        ),
        actions: [
          LinkButton('Garder', () => Navigator.pop(context, false)),
          LinkButton('Supprimer', () => Navigator.pop(context, true)),
        ],
      ),
    ) ??
    false;

/// Relit le catalogue. Sans réseau, le changement déjà accepté viendra plus
/// tard.
Future<void> reloadSongs(CatalogueController catalogue) async {
  try {
    await catalogue.refresh();
  } on ApiException {
    // La prochaine mise à jour s'en chargera.
  }
}

/// Les trois points d'un chant, pour ceux qui peuvent le modifier.
class SongMenu extends ConsumerWidget {
  const SongMenu(this.work, {super.key});

  final WorkDetail work;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    if (!await _confirm(context, 'Supprimer « ${work.title} » ?')) return;
    final catalogue = ref.read(catalogueProvider.notifier);
    final player = ref.read(playerProvider.notifier);
    final playing = ref.read(playerProvider)?.work.id == work.id;
    try {
      await ref.read(apiProvider).delete('works/${work.id}/edit/');
    } on ApiException catch (error) {
      if (context.mounted) showMessage(context, error.message);
      return;
    }
    if (playing) await player.close();
    if (context.mounted) {
      showMessage(context, 'Chant supprimé.');
      goBack(context);
    }
    await reloadSongs(catalogue);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rights = ref.watch(rightsProvider(work.id)).value ?? _nothing;
    if (!rights.work && rights.resources.isEmpty) {
      return const SizedBox.shrink();
    }
    return PopupMenuButton<VoidCallback>(
      tooltip: 'Options du chant',
      color: AppColors.surfaceHigh,
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      style: IconButton.styleFrom(
        backgroundColor: AppColors.ebony,
        fixedSize: const Size.square(44),
      ),
      icon: const AppIcon('dots', color: AppColors.text),
      onSelected: (action) => action(),
      itemBuilder: (_) => [
        for (final (icon, label, action) in [
          (
            'edit',
            'Modifier le chant',
            () => openPage(context, '/song/${work.id}/edit'),
          ),
          if (rights.work)
            ('trash', 'Supprimer le chant', () => _delete(context, ref)),
        ])
          PopupMenuItem(
            value: action,
            child: Row(
              spacing: 13,
              children: [
                AppIcon(icon, size: 20, color: AppColors.honey),
                Flexible(child: Text(label, style: body(15.5, 500))),
              ],
            ),
          ),
      ],
    );
  }
}

/// La fiche du chant, puis chacun de ses contenus.
class ManageSongPage extends ConsumerWidget {
  const ManageSongPage(this.id, {super.key});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(workProvider(id));
    final allowed = ref.watch(rightsProvider(id));
    final (work, rights) = (song.value, allowed.value);
    final problem = song.error ?? allowed.error;
    return AppPage(
      children: [
        BackHeader(
          'Modifier le chant',
          subtitle: work?.title,
          onBack: () => goBack(context, '/song/$id'),
        ),
        const SizedBox(height: 18),
        if (work != null && rights != null)
          ..._content(context, work, rights)
        else if (problem != null && !song.isLoading && !allowed.isLoading)
          ErrorPanel(
            '$problem',
            onRetry: () => ref
              ..invalidate(workProvider(id))
              ..invalidate(rightsProvider(id)),
          )
        else
          const Padding(padding: EdgeInsets.all(60), child: SoundLoader()),
      ],
    );
  }

  List<Widget> _content(BuildContext context, WorkDetail work, Rights rights) {
    final files = [
      for (final version in work.versions)
        for (final resource in version.resources)
          if (rights.resources.contains(resource.id)) (version, resource),
    ];
    return [
      if (rights.work) ...[_SheetForm(work), const SizedBox(height: 28)],
      if (files.isNotEmpty) ...[
        Text('Contenus', style: body(18, 700)),
        const SizedBox(height: 6),
        for (final (version, resource) in files)
          _Line(work, version, resource, key: ValueKey(resource.id)),
      ],
      if (!rights.work && files.isEmpty)
        const InfoPanel('Tu ne peux pas modifier ce chant.')
      else ...[
        const SizedBox(height: 14),
        AppButton(
          'Ajouter un contenu',
          icon: 'plus',
          secondary: true,
          onPressed: () => openPage(context, '/song/${work.id}/add'),
        ),
      ],
    ];
  }
}

class _SheetForm extends ConsumerStatefulWidget {
  const _SheetForm(this.work);

  final WorkDetail work;

  @override
  ConsumerState<_SheetForm> createState() => _SheetFormState();
}

class _SheetFormState extends ConsumerState<_SheetForm> with FormSending {
  late final _title = TextEditingController(text: widget.work.title);
  late final _author = TextEditingController(text: widget.work.author);
  late final _composer = TextEditingController(text: widget.work.composer);
  late final _about = TextEditingController(text: widget.work.description);

  /// La catégorie choisie ici ; rien tant qu'on n'y touche pas.
  (CategoryRow?,)? _category;

  @override
  void dispose() {
    for (final field in [_title, _author, _composer, _about]) {
      field.dispose();
    }
    super.dispose();
  }

  void _save() {
    final work = widget.work;
    if (_title.text.trim().isEmpty) {
      refuse({'title': 'À remplir.'});
      return;
    }
    final changes = {
      for (final (name, field, before) in [
        ('title', _title, work.title),
        ('author', _author, work.author),
        ('composer', _composer, work.composer),
        ('description', _about, work.description),
      ])
        if (field.text.trim() != before) name: field.text.trim(),
      if (_category case (final chosen,)) 'category': chosen?.id,
    };
    if (changes.isEmpty) {
      showMessage(context, 'Aucune modification.');
      return;
    }
    submit(() async {
      final catalogue = ref.read(catalogueProvider.notifier);
      await ref.read(apiProvider).patch('works/${work.id}/edit/', changes);
      await reloadSongs(catalogue);
      if (!mounted) return;
      _category = null;
      showMessage(context, 'Chant modifié.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final work = widget.work;
    final categories = ref.watch(categoriesProvider).value;
    final chosen = switch (_category) {
      (final category,) => category,
      null => categories?.where((c) => c.label == work.category).firstOrNull,
    };
    // Une catégorie retirée des choix reste sur ses anciens chants.
    final old = _category == null && chosen == null ? work.category : null;
    const fields = {'title', 'author', 'composer', 'description', 'category'};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null && !error!.fields.keys.any(fields.contains)) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 14),
        ],
        for (final (name, label, field, lines) in [
          ('title', 'Titre', _title, 1),
          ('author', 'Auteur', _author, 1),
          ('composer', 'Compositeur', _composer, 1),
        ]) ...[
          AppField(
            label,
            field,
            lines: lines,
            capitalization: TextCapitalization.sentences,
            error: fieldError(name),
          ),
          const SizedBox(height: 14),
        ],
        SelectField<CategoryRow>(
          'Catégorie',
          value: chosen,
          options: categories,
          textOf: (category) => category.label,
          noneLabel: old == null ? 'Aucune' : null,
          placeholder: old ?? 'Choisir',
          error: fieldError('category'),
          onChanged: (category) => setState(() => _category = (category,)),
        ),
        const SizedBox(height: 14),
        AppField(
          'Description (facultative)',
          _about,
          lines: 3,
          capitalization: TextCapitalization.sentences,
          error: fieldError('description'),
        ),
        const SizedBox(height: 18),
        AppButton('Enregistrer', busy: busy, onPressed: _save),
      ],
    );
  }
}

String _kindOf(Resource resource) => switch (resource.kind) {
  'AUDIO' => 'Audio ${resource.duration}',
  'SCORE' =>
    resource.pages == 1
        ? 'Partition 1 page'
        : 'Partition ${resource.pages} pages',
  _ => 'Paroles',
};

class _Line extends StatelessWidget {
  const _Line(this.work, this.version, this.resource, {super.key});

  final WorkDetail work;
  final Version version;
  final Resource resource;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: () => showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ContentSheet(work, version, resource),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        spacing: 13,
        children: [
          AppIcon(switch (resource.kind) {
            'AUDIO' => 'audio',
            'SCORE' => 'sheet',
            _ => 'text',
          }, color: AppColors.honey),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  resource.kind == 'LYRICS' ? 'Paroles' : resource.part.name,
                  style: body(15.5, 600),
                ),
                Text(
                  [
                    if (resource.kind != 'LYRICS') _kindOf(resource),
                    if (work.versions.length > 1) version.label,
                    if (resource.kind == 'LYRICS' &&
                        resource.language.isNotEmpty)
                      resource.language,
                  ].join(' · '),
                  style: body(13, 400, AppColors.textSoft),
                ),
              ],
            ),
          ),
          const AppIcon('right', size: 16, color: AppColors.textSoft),
        ],
      ),
    ),
  );
}

/// Un contenu : sa voix, son fichier, ou sa suppression.
class _ContentSheet extends ConsumerStatefulWidget {
  const _ContentSheet(this.work, this.version, this.resource);

  final WorkDetail work;
  final Version version;
  final Resource resource;

  @override
  ConsumerState<_ContentSheet> createState() => _ContentSheetState();
}

class _ContentSheetState extends ConsumerState<_ContentSheet> with FormSending {
  /// Choisis ici. Rien n'est envoyé avant « Valider ».
  Voice? _voice;
  List<PickedFile> _files = const [];
  ChosenSound? _sound;
  bool _reading = false;

  /// Part déjà envoyée, de 0 à 1.
  double? _sent;

  Resource get _resource => widget.resource;
  bool get _audio => _resource.kind == 'AUDIO';
  String get _path => 'resources/${_resource.id}/';

  void _choose(ChosenSound sound) => setState(() {
    _sound = sound;
    _files = [sound.file];
    error = null;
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
      setState(() {
        _files = files;
        error = null;
      });
    } on ApiException catch (refused) {
      if (mounted) setState(() => error = refused);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Future<void> _send({bool sure = false}) => ref
      .read(apiProvider)
      .uploadFiles(
        '${_path}files/',
        _files,
        fields: {if (sure) 'similar_choice': 'DISTINCT'},
        onSent: (part) {
          if (mounted) setState(() => _sent = part);
        },
      );

  void _save() => submit(() async {
    final catalogue = ref.read(catalogueProvider.notifier);
    var changed = false;
    try {
      if (_voice case final voice?) {
        await ref.read(apiProvider).patch(_path, {
          'voice': voice.code == 'FULL' ? null : voice.code,
        });
        changed = true;
      }
      if (_files.isNotEmpty) {
        try {
          await _send();
        } on ApiException catch (error) {
          if (error.code != 'similar_found' || !mounted) rethrow;
          if (!await confirmSame(context, error)) return;
          await _send(sure: true);
        }
        changed = true;
      }
    } finally {
      if (mounted) setState(() => _sent = null);
      // La voix a pu passer, même si le fichier est refusé.
      if (changed) await reloadSongs(catalogue);
    }
    if (!mounted) return;
    showMessage(context, 'Contenu modifié.');
    Navigator.pop(context);
  });

  Future<void> _delete() async {
    final what = switch (_resource.kind) {
      'AUDIO' => 'l’audio ${_resource.part.name}',
      'SCORE' => 'la partition ${_resource.part.name}',
      _ => 'les paroles',
    };
    if (!await _confirm(context, 'Supprimer $what ?') || !mounted) return;
    await submit(() async {
      final catalogue = ref.read(catalogueProvider.notifier);
      final player = ref.read(playerProvider.notifier);
      final playing = ref.read(playerProvider)?.audio.id == _resource.id;
      await ref.read(apiProvider).delete(_path);
      if (playing) await player.close();
      if (!mounted) return;
      showMessage(context, 'Contenu supprimé.');
      final last = widget.work.versions.expand((v) => v.resources).length == 1;
      Navigator.pop(context);
      // Sans contenu, le chant n'existe plus pour personne.
      if (last) ref.read(routerProvider).go('/home');
      await reloadSongs(catalogue);
    });
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = _resource.kind == 'LYRICS';
    final voices = lyrics ? null : ref.watch(voicesProvider).value;
    final voice = _voice ?? _resource.part;
    final size = _files.fold(0, (sum, file) => sum + file.size);
    return PopScope(
      canPop: !busy,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(lyrics ? 'Paroles' : _resource.part.name, style: title(22)),
              const SizedBox(height: 4),
              Text(
                lyrics ? widget.work.title : _kindOf(_resource),
                style: body(14, 500, AppColors.textSoft),
              ),
              const SizedBox(height: 16),
              if (error != null) ...[
                ErrorPanel(
                  fieldError('files') ?? fieldError('voice') ?? error!.message,
                ),
                const SizedBox(height: 14),
              ],
              if (lyrics)
                AppButton(
                  'Corriger les paroles',
                  icon: 'edit',
                  onPressed: busy
                      ? null
                      : () {
                          Navigator.pop(context);
                          ref
                              .read(routerProvider)
                              .push(
                                '/song/${widget.work.id}/lyrics/'
                                '${widget.version.id}',
                              );
                        },
                )
              else ...[
                SelectField<Voice>(
                  'Voix',
                  value: voices?.where((v) => v.code == voice.code).firstOrNull,
                  options: busy ? null : voices,
                  textOf: (voice) => voice.name,
                  placeholder: voice.name,
                  onChanged: (choice) => setState(
                    () => _voice = choice?.code == _resource.voice
                        ? null
                        : choice,
                  ),
                ),
                if (ref.watch(deviceProvider).canStore) ...[
                  const SizedBox(height: 14),
                  AppButton(
                    _files.isEmpty
                        ? 'Remplacer le fichier'
                        : 'Choisir un autre fichier',
                    icon: _audio ? 'audio' : 'sheet',
                    secondary: true,
                    busy: _reading,
                    onPressed: busy ? null : _pick,
                  ),
                ],
                if (_sound case final sound?) ...[
                  const SizedBox(height: 10),
                  SoundChoice(sound, busy || _reading ? null : _choose),
                ] else if (_files.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '${_files.map((file) => file.name).join(', ')} · '
                    '${formatSize(size)}',
                    style: body(14, 500, AppColors.textSoft),
                  ),
                ],
                if (_sent case final sent?) ...[
                  const SizedBox(height: 12),
                  Bar(sent, height: 8),
                ],
                const SizedBox(height: 18),
                AppButton(
                  'Valider',
                  busy: busy,
                  onPressed:
                      _voice == null && _files.isEmpty ||
                          _reading ||
                          (_sound?.tooHeavy ?? false)
                      ? null
                      : _save,
                ),
              ],
              const SizedBox(height: 10),
              AppButton(
                'Supprimer',
                icon: 'trash',
                secondary: true,
                onPressed: busy ? null : _delete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
