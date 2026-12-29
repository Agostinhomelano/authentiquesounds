import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../library/manage.dart';
import '../library/models.dart';
import '../library/repository.dart';
import '../library/score_page.dart';
import '../library/work_widgets.dart';
import '../lists/list_sheets.dart';
import '../player/player.dart';
import 'paged.dart';

/// Les chants qui se ressemblent. Une personne décide, rien n'est automatique.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  bool _decided = false;

  @override
  Widget build(BuildContext context) => PagedPage(
    'Doublons',
    path: _decided ? 'duplicates/?decided=true' : 'duplicates/',
    empty: _decided ? 'Aucune décision.' : 'Aucun doublon à vérifier.',
    choices: ChoiceStrip([
      ChoiceButton(
        'À vérifier',
        !_decided,
        () => setState(() => _decided = false),
      ),
      ChoiceButton('Décidés', _decided, () => setState(() => _decided = true)),
    ]),
    line: (row) {
      final resource = Resource.fromJson(row['resource'] as Json);
      return PagedLine(
        row['title'] as String,
        [
          _nameOf(resource),
          if (_decided)
            _decisions[row['decision']] ?? ''
          else
            'Ressemble à « ${row['matched_title']} »',
        ],
        _decided ? _UndoSheet(row) : _DecideSheet(row),
        icon: 'merge',
        key: ValueKey(row['id']),
      );
    },
  );
}

const _decisions = {
  'DISTINCT': 'Gardés séparés',
  'ATTACHED': 'Rangé dans le chant existant',
  'NEW_VERSION': 'Ajouté comme autre version',
};

String _nameOf(Resource resource) => contentName(
  resource.kind,
  resource.kind == 'LYRICS' ? null : resource.part.name,
);

/// Un contenu à écouter ou à lire, même s'il n'est pas encore publié.
class _Content extends ConsumerWidget {
  const _Content(this.label, this.title, this.work, this.json);

  final String label;
  final String title;
  final String work;

  /// Vide : seul le titre se ressemble.
  final Json? json;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final json = this.json;
    final resource = json == null ? null : Resource.fromJson(json);
    final now = ref.watch(playerProvider);
    final mine = resource != null && now?.audio.id == resource.id;
    final playing = mine && now!.playing;
    // Le chant n'est pas dans la bibliothèque : on le compose pour le lecteur.
    WorkDetail preview() => WorkDetail.fromJson({
      'id': work,
      'title': title,
      'author': '',
      'composer': '',
      'category': null,
      'audio': <String>[],
      'score': <String>[],
      'has_lyrics': false,
      'description': '',
      'aliases': <String>[],
      'versions': [
        {
          'id': work,
          'label': 'À vérifier',
          'key_signature': '',
          'arranger': '',
          'resources': [json],
        },
      ],
    });
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surfaceHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: body(12.5, 600, AppColors.textSoft)),
            Text(title, style: body(17, 700)),
            if (resource != null) ...[
              Text(
                [
                  _nameOf(resource),
                  if (resource.kind == 'AUDIO') resource.duration,
                ].join(' · '),
                style: body(14, 500, AppColors.honey),
              ),
              Text(
                [
                  resource.contributor['name'],
                  resource.contributor['community'],
                ].nonNulls.join(' · '),
                style: body(13, 400, AppColors.textSoft),
              ),
              const SizedBox(height: 10),
              switch (resource.kind) {
                'AUDIO' => AppButton(
                  playing ? 'Pause' : 'Écouter',
                  icon: playing ? 'pause' : 'play',
                  busy: mine && now!.loading,
                  onPressed: () {
                    final player = ref.read(playerProvider.notifier);
                    if (mine) {
                      player.toggle();
                    } else {
                      final song = preview();
                      final version = song.versions.single;
                      player.open(song, version, version.resources.single);
                    }
                  },
                ),
                'SCORE' => AppButton(
                  'Voir la partition',
                  icon: 'sheet',
                  onPressed: () =>
                      Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ScorePage(
                            work,
                            resource.id,
                            preview: (title: title, score: resource),
                          ),
                        ),
                      ),
                ),
                _ => Text(
                  resource.text,
                  maxLines: 12,
                  overflow: TextOverflow.ellipsis,
                  style: body(14.5),
                ),
              },
            ] else ...[
              const SizedBox(height: 8),
              LinkButton(
                'Ouvrir le chant',
                () => openPage(context, '/song/$work'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

List<Widget> _both(Json row) => [
  Text('Est-ce le même chant ?', style: title(22)),
  const SizedBox(height: 14),
  _Content(
    'Nouveau',
    row['title'] as String,
    row['work'] as String,
    row['resource'] as Json,
  ),
  _Content(
    'Déjà dans la bibliothèque',
    row['matched_title'] as String,
    row['matched_work'] as String,
    row['matched_resource'] as Json?,
  ),
];

class _DecideSheet extends ConsumerStatefulWidget {
  const _DecideSheet(this.row);

  final Json row;

  @override
  ConsumerState<_DecideSheet> createState() => _DecideSheetState();
}

class _DecideSheetState extends ConsumerState<_DecideSheet> with FormSending {
  final _label = TextEditingController();

  /// DISTINCT, ATTACHED, NEW_VERSION, ou REMOVE pour la corbeille.
  String? _choice;
  late final _versions = (widget.row['matched_versions'] as List).cast<Json>();
  late Json? _version = _versions.firstOrNull;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _save() {
    final row = widget.row;
    final label = _label.text.trim();
    if (_choice == 'NEW_VERSION' && label.isEmpty) {
      refuse({'label': 'À remplir.'});
      return;
    }
    submit(() async {
      final api = ref.read(apiProvider);
      final catalogue = ref.read(catalogueProvider.notifier);
      if (_choice == 'REMOVE') {
        await api.delete('resources/${(row['resource'] as Json)['id']}/');
      } else {
        await api.post('duplicates/${row['id']}/decide/', {
          'decision': _choice,
          if (_choice == 'ATTACHED') 'version': ?_version?['id'],
          if (_choice == 'NEW_VERSION') 'label': label,
        });
      }
      ref.invalidate(pagedProvider);
      await reloadSongs(catalogue);
      if (!mounted) return;
      showMessage(
        context,
        _choice == 'REMOVE' ? 'Contenu mis à la corbeille.' : 'C’est décidé.',
      );
      Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final same = row['work'] == row['matched_work'];
    return SheetFrame(
      children: [
        ..._both(row),
        for (final (code, text, details) in [
          (
            'DISTINCT',
            same ? 'Garder les deux' : 'Non, ce sont deux chants',
            'Le nouveau est publié à part',
          ),
          if (!same) ...[
            (
              'ATTACHED',
              'Oui, c’est le même chant',
              'Le contenu est rangé dans « ${row['matched_title']} »',
            ),
            (
              'NEW_VERSION',
              'Oui, mais une autre version',
              'Autre arrangement ou autre tonalité',
            ),
          ],
          ('REMOVE', 'C’est une copie en trop', 'Elle va dans la corbeille'),
        ])
          ChoiceRow(
            text,
            details,
            _choice == code,
            () => setState(() => _choice = code),
          ),
        if (_choice == 'ATTACHED' && _versions.length > 1) ...[
          const SizedBox(height: 12),
          SelectField<Json>(
            'Version',
            value: _version,
            options: _versions,
            textOf: (version) => version['label'] as String,
            onChanged: (version) => setState(() => _version = version),
          ),
        ],
        if (_choice == 'NEW_VERSION') ...[
          const SizedBox(height: 12),
          AppField(
            'Nom de la version',
            _label,
            placeholder: 'Arrangement en sol',
            capitalization: TextCapitalization.sentences,
            error: fieldError('label'),
          ),
        ],
        const SizedBox(height: 16),
        if (error != null && fieldError('label') == null) ...[
          ErrorPanel(error!.fields.values.firstOrNull ?? error!.message),
          const SizedBox(height: 14),
        ],
        AppButton(
          'Valider',
          busy: busy,
          onPressed: _choice == null ? null : _save,
        ),
      ],
    );
  }
}

class _UndoSheet extends ConsumerStatefulWidget {
  const _UndoSheet(this.row);

  final Json row;

  @override
  ConsumerState<_UndoSheet> createState() => _UndoSheetState();
}

class _UndoSheetState extends ConsumerState<_UndoSheet> with FormSending {
  void _undo() => submit(() async {
    final catalogue = ref.read(catalogueProvider.notifier);
    await ref
        .read(apiProvider)
        .post('duplicates/${widget.row['id']}/undo/', const {});
    ref.invalidate(pagedProvider);
    await reloadSongs(catalogue);
    if (!mounted) return;
    showMessage(context, 'Décision annulée.');
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final date = row['decided_at'] as String;
    final late = DateTime.now().difference(DateTime.parse(date)).inDays >= 30;
    return SheetFrame(
      children: [
        ..._both(row),
        Text(_decisions[row['decision']] ?? '', style: body(16, 700)),
        Text(
          [row['decided_by'], dayTime(date)].nonNulls.join(' · '),
          style: body(13.5, 400, AppColors.textSoft),
        ),
        const SizedBox(height: 14),
        if (late)
          Text(
            'Après 30 jours, une décision ne s’annule plus.',
            style: body(14, 400, AppColors.textSoft),
          )
        else ...[
          Text(
            'Si tu annules, le contenu sera caché jusqu’à la prochaine '
            'décision.',
            style: body(14, 400, AppColors.textSoft),
          ),
          const SizedBox(height: 14),
          if (error != null) ...[
            ErrorPanel(error!.message),
            const SizedBox(height: 14),
          ],
          AppButton(
            'Annuler cette décision',
            secondary: true,
            busy: busy,
            onPressed: _undo,
          ),
        ],
      ],
    );
  }
}
