import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../library/lyrics_editor.dart';
import '../library/repository.dart';
import '../library/work_widgets.dart';

typedef _Row = Map<String, dynamic>;
typedef _Rows = ({List<_Row> rows, bool more});

/// `path` : l'adresse, et `pages` : combien de pages de 30 sont montrées.
final _changesProvider = FutureProvider.autoDispose
    .family<_Rows, ({String path, int pages})>((ref, query) async {
      final api = ref.watch(apiProvider);
      final rows = <_Row>[];
      var more = true;
      for (var page = 1; more && page <= query.pages; page++) {
        final json = await api.get(query.path, {'page': '$page'}) as _Row;
        rows.addAll((json['results'] as List).cast<_Row>());
        more = json['next'] != null;
      }
      return (rows: rows, more: more);
    });

String _day(String date) {
  final d = DateTime.parse(date).toLocal();
  String two(int n) => '$n'.padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)}:'
      '${two(d.minute)}';
}

/// Toutes les corrections de paroles : celles faites pour tout le monde, et les
/// versions personnelles des membres.
class LyricsChangesPage extends ConsumerStatefulWidget {
  const LyricsChangesPage({super.key});

  @override
  ConsumerState<LyricsChangesPage> createState() => _LyricsChangesPageState();
}

class _LyricsChangesPageState extends ConsumerState<LyricsChangesPage> {
  bool _copies = false;
  int _pages = 1;

  void _choose(bool copies) => setState(() {
    _copies = copies;
    _pages = 1;
  });

  @override
  Widget build(BuildContext context) {
    final query = (
      path: _copies ? 'lyrics/copies/' : 'lyrics/edits/',
      pages: _pages,
    );
    final list = ref.watch(_changesProvider(query));
    final data = list.value;
    return AppPage(
      onRefresh: () async {
        ref.invalidate(_changesProvider);
        try {
          await ref.read(_changesProvider(query).future);
        } on ApiException {
          // La page montre déjà l'erreur.
        }
      },
      children: [
        BackHeader(
          'Paroles corrigées',
          onBack: () => goBack(context, '/profile'),
        ),
        const SizedBox(height: 18),
        ChoiceStrip([
          ChoiceButton('Pour tous', !_copies, () => _choose(false)),
          ChoiceButton('Versions personnelles', _copies, () => _choose(true)),
        ]),
        const SizedBox(height: 18),
        if (list.hasError && !list.isLoading)
          ErrorPanel(
            '${list.error}',
            onRetry: () => ref.invalidate(_changesProvider(query)),
          )
        else if (data == null)
          const Center(child: CircularProgressIndicator())
        else if (data.rows.isEmpty)
          Text(
            _copies
                ? 'Aucun membre n’a de version personnelle.'
                : 'Aucune correction pour le moment.',
            style: body(15, 400, AppColors.textSoft),
          )
        else ...[
          for (final row in data.rows) _line(row),
          if (data.more)
            LinkButton('Voir la suite', () => setState(() => _pages++)),
        ],
      ],
    );
  }

  Widget _line(_Row row) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          backgroundColor: AppColors.surface,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => _ChangeSheet(row, copy: _copies),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row['title'] as String, style: body(15.5, 600)),
                    Text(
                      '${row['member']} · '
                      '${_day((row['updated_at'] ?? row['created_at']) as String)}',
                      style: body(13, 400, AppColors.textSoft),
                    ),
                  ],
                ),
              ),
              const AppIcon('right', size: 17, color: AppColors.textSoft),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ChangeSheet extends ConsumerStatefulWidget {
  const _ChangeSheet(this.row, {required this.copy});

  final _Row row;
  final bool copy;

  @override
  ConsumerState<_ChangeSheet> createState() => _ChangeSheetState();
}

class _ChangeSheetState extends ConsumerState<_ChangeSheet> with FormSending {
  _Row get _row => widget.row;
  String get _path =>
      'lyrics/${widget.copy ? 'copies' : 'edits'}/${_row['id']}/';

  void _do(String done, Future<void> Function(ApiClient api) action) =>
      submit(() async {
        await action(ref.read(apiProvider));
        ref.invalidate(_changesProvider);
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
          '${_row['member']} retrouvera les paroles de tout le monde.',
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
      note: 'Seule la version de ${_row['member']} change.',
      actions: [
        (
          label: 'Enregistrer',
          done: 'Version corrigée.',
          save: (text, translation) async {
            await api.patch(_path, {'text': text, 'translation': translation});
            if (mounted) ref.invalidate(_changesProvider);
          },
        ),
      ],
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final _Row before;
    final _Row after;
    if (widget.copy) {
      before = {
        'text': _row['original'],
        'translation': _row['original_translation'],
      };
      after = {'text': _row['text'], 'translation': _row['translation']};
    } else {
      before = _row['before'] as _Row;
      after = _row['after'] as _Row;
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
                'Mettre pour tout le monde',
                busy: busy,
                onPressed: () => _do(
                  'C’est maintenant le texte de tout le monde.',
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
                'Ces paroles ont encore changé depuis, ou cette correction est '
                'déjà annulée.',
                style: body(14, 400, AppColors.textSoft),
              )
            else
              AppButton(
                'Annuler cette correction',
                busy: busy,
                onPressed: () => _do(
                  'Les paroles d’avant sont revenues.',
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
