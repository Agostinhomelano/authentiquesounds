import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../library/manage.dart';
import '../library/repository.dart';
import 'paged.dart';

String _what(Json row) => row['resource'] == null
    ? 'Chant entier'
    : contentName(row['kind'], row['voice_label']);

/// Ce qui a été supprimé. Rien ne s'efface : tout peut revenir.
class TrashPage extends StatelessWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context) => PagedPage(
    'Corbeille',
    path: 'trash/',
    empty: 'La corbeille est vide.',
    line: (row) => PagedLine(
      row['title'] as String,
      [
        _what(row),
        '${row['removed_by']} · ${dayTime(row['created_at'] as String)}',
      ],
      _TrashSheet(row),
      icon: 'trash',
      key: ValueKey(row['id']),
    ),
  );
}

class _TrashSheet extends ConsumerStatefulWidget {
  const _TrashSheet(this.row);

  final Json row;

  @override
  ConsumerState<_TrashSheet> createState() => _TrashSheetState();
}

class _TrashSheetState extends ConsumerState<_TrashSheet> with FormSending {
  void _restore() => submit(() async {
    final catalogue = ref.read(catalogueProvider.notifier);
    await ref
        .read(apiProvider)
        .post('trash/${widget.row['id']}/restore/', const {});
    ref.invalidate(pagedProvider);
    await reloadSongs(catalogue);
    if (!mounted) return;
    showMessage(context, 'Restauré.');
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    return SheetFrame(
      children: [
        Text(row['title'] as String, style: title(22)),
        const SizedBox(height: 6),
        Text(
          [_what(row), ?row['version_label']].join(' · '),
          style: body(15, 600, AppColors.honey),
        ),
        const SizedBox(height: 6),
        Text(
          'Supprimé par ${row['removed_by']}\n'
          'le ${dayTime(row['created_at'] as String)}',
          style: body(14, 400, AppColors.textSoft),
        ),
        const SizedBox(height: 18),
        if (error != null) ...[
          ErrorPanel(fieldError('non_field_errors') ?? error!.message),
          const SizedBox(height: 14),
        ],
        AppButton('Restaurer', busy: busy, onPressed: _restore),
      ],
    );
  }
}
