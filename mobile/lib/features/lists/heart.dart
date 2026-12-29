import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import 'list_sheets.dart';
import 'lists.dart';

/// Le cœur d'un chant. Plein : il est dans les favoris.
class HeartButton extends ConsumerWidget {
  const HeartButton(this.work, {super.key, this.background});

  final String work;
  final Color? background;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loved = ref.watch(
      listsProvider.select(
        (lists) =>
            lists.value?.any((l) => l.isFavorites && l.works.contains(work)) ??
            false,
      ),
    );
    return RoundButton(
      loved ? 'heartf' : 'heart',
      loved ? 'Retirer des favoris' : 'Ajouter aux favoris',
      () {
        if (ref.read(sessionProvider).member == null) {
          showMessage(context, 'Connecte-toi pour garder tes favoris.');
          openPage(context, '/login');
          return;
        }
        tryChange(
          context,
          () => ref.read(listsProvider.notifier).love(work, loved: !loved),
        );
      },
      color: loved ? AppColors.amber : AppColors.text,
      background: background,
    );
  }
}
