import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';

/// Les trois points en haut à droite des onglets.
class MoreMenu extends ConsumerWidget {
  const MoreMenu({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider.select((s) => s.member != null));
    return PopupMenuButton<String>(
      tooltip: 'Menu',
      color: AppColors.surfaceHigh,
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      icon: const AppIcon('dots', size: 24, color: AppColors.text),
      onSelected: (path) => openPage(context, path),
      itemBuilder: (_) => [
        for (final (path, icon, label) in [
          if (member)
            ('/profile', 'user', 'Mon profil')
          else
            ('/login', 'user', 'Se connecter'),
          ('/downloads', 'dl', 'Téléchargements'),
          ('/settings', 'gear', 'Paramètres'),
        ])
          PopupMenuItem(
            value: path,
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

/// Le titre d'un onglet, avec son menu.
class TabHeader extends StatelessWidget {
  const TabHeader(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (!WideScreen.of(context)) ...[
        const AppLogo(36),
        const SizedBox(width: 11),
      ],
      Expanded(
        child: Semantics(header: true, child: Text(text, style: title(26))),
      ),
      ?action,
      if (!WideScreen.of(context)) const MoreMenu(),
    ],
  );
}
