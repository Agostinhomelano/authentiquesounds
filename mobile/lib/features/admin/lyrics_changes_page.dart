import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../library/lyrics_editor.dart';
import '../library/repository.dart';
import '../library/work_widgets.dart';
import 'paged.dart';

/// Toutes les corrections de paroles : celles faites pour tout le monde, et les
/// versions personnelles des membres.
class LyricsChangesPage extends StatefulWidget {
  const LyricsChangesPage({super.key});

  @override
  State<LyricsChangesPage> createState() => _LyricsChangesPageState();
}

class _LyricsChangesPageState extends State<LyricsChangesPage> {
  bool _copies = false;

  void _choose(bool copies) => setState(() => _copies = copies);

  @override
  Widget build(BuildContext context) => PagedPage(
    'Paroles corrigées',
    path: _copies ? 'lyrics/copies/' : 'lyrics/edits/',
    empty: _copies
        ? 'Aucune version personnelle.'
        : 'Aucune correction pour le moment.',
    choices: ChoiceStrip([
      ChoiceButton('Pour tous', !_copies, () => _choose(false)),
      ChoiceButton('Versions personnelles', _copies, () => _choose(true)),
    ]),
    line: (row) => PagedLine(row['title'] as String, [
      '${row['member']} · '
          '${dayTime((row['updated_at'] ?? row['created_at']) as String)}',
    ], _ChangeSheet(row, copy: _copies)),
  );
}

class _ChangeSheet extends ConsumerStatefulWidget {
  const _ChangeSheet(this.row, {required this.copy});

  final Json row;
  final bool copy;

  @override
  ConsumerState<_ChangeSheet> createState() => _ChangeSheetState();
}

class _ChangeSheetState extends ConsumerState<_ChangeSheet> with FormSending {
  Json get _row => widget.row;
  String get _path =>
      'lyrics/${widget.copy ? 'copies' : 'edits'}/${_row['id']}/';

  void _do(String done, Future<void> Function(ApiClient api) action) =>
      submit(() async {
        await action(ref.read(apiProvider));
        ref.invalidate(pagedProvider);
        try {
          await ref.read(catalogueProvider.notifier).refresh();
        } on ApiException {
          // C'est fait : les paroles se mettront à jour plus tard.
        }
        if (!mounted) return;
        showMessage(context, done);
        Navigator.pop(context);
      });

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Supprimer cette version ?', style: title(21)),
        content: Text(
          '${_row['member']} retrouvera la version officielle.',
          style: body(14.5, 400, AppColors.textSoft),
        ),
        actions: [
          LinkButton('Garder', () => Navigator.pop(context, false)),
          LinkButton('Supprimer', () => Navigator.pop(context, true)),
        ],
      ),
    );
    if (sure == true && mounted) {
      _do('Version supprimée.', (api) => api.delete(_path));
    }
  }

  Future<void> _edit() async {
    final api = ref.read(apiProvider);
    await editLyrics(
      context,
      song: '${_row['title']} · ${_row['member']}',
      text: _row['text'] as String,
      translation: _row['translation'] as String,
      actions: [
        (
          label: 'Enregistrer',
          done: 'Version corrigée.',
          save: (text, translation) async {
            await api.patch(_path, {'text': text, 'translation': translation});
            if (mounted) ref.invalidate(pagedProvider);
          },
        ),
      ],
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final Json before;
    final Json after;
    if (widget.copy) {
      before = {
        'text': _row['original'],
        'translation': _row['original_translation'],
      };
      after = {'text': _row['text'], 'translation': _row['translation']};
    } else {
      before = _row['before'] as Json;
      after = _row['after'] as Json;
    }
    final undone = !widget.copy && _row['is_current'] == false;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(_row['title'] as String, style: title(22)),
            const SizedBox(height: 4),
            Text(
              'Corrigé par ${_row['member']}',
              style: body(14, 500, AppColors.textSoft),
            ),
            const SizedBox(height: 16),
            for (final (key, name) in const [
              ('text', 'Paroles'),
              ('translation', 'Traduction'),
            ])
              if (before[key] != after[key]) ...[
                _words(
                  '$name ${widget.copy ? 'de tous' : 'avant'}',
                  before[key] as String? ?? '',
                ),
                _words(
                  '$name ${widget.copy ? 'de ce membre' : 'après'}',
                  after[key] as String? ?? '',
                ),
              ],
            if (error != null) ...[
              ErrorPanel(fieldError('non_field_errors') ?? error!.message),
              const SizedBox(height: 14),
            ],
            if (widget.copy) ...[
              AppButton(
                'Publier pour tous',
                busy: busy,
                onPressed: () => _do(
                  'Paroles publiées pour tous.',
                  (api) => api.post('${_path}publish/', const {}),
                ),
              ),
              const SizedBox(height: 10),
              AppButton(
                'Modifier',
                icon: 'edit',
                secondary: true,
                onPressed: busy ? null : _edit,
              ),
              const SizedBox(height: 10),
              AppButton(
                'Supprimer',
                icon: 'trash',
                secondary: true,
                onPressed: busy ? null : _delete,
              ),
            ] else if (undone)
              Text(
                'Cette correction ne peut plus être annulée.',
                style: body(14, 400, AppColors.textSoft),
              )
            else
              AppButton(
                'Annuler cette correction',
                busy: busy,
                onPressed: () => _do(
                  'Correction annulée.',
                  (api) => api.post('${_path}undo/', const {}),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _words(String name, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: body(13, 700, AppColors.amber)),
        const SizedBox(height: 4),
        Text(text.isEmpty ? '(aucune)' : text, style: body(15)),
      ],
    ),
  );
}
