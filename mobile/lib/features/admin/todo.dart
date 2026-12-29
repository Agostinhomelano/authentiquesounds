import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import 'paged.dart';

/// Sur l'accueil d'un administrateur, seulement s'il y a quelque chose à faire.
class TodoNotice extends ConsumerWidget {
  const TodoNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admin = ref.watch(
      sessionProvider.select((s) => s.member?.isAdministrator ?? false),
    );
    if (!admin) return const SizedBox.shrink();
    int count(String path) =>
        ref.watch(pagedProvider((path: path, pages: 1))).value?.count ?? 0;
    final reports = count('reports/');
    final duplicates = count('duplicates/');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (number, icon, one, many, page) in [
          (reports, 'flag', 'signalement', 'signalements', '/reports'),
          (duplicates, 'merge', 'doublon', 'doublons', '/duplicates'),
        ])
          if (number > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: AppButton(
                '$number ${number == 1 ? one : many} à vérifier',
                icon: icon,
                secondary: true,
                onPressed: () => openPage(context, page),
              ),
            ),
      ],
    );
  }
}
