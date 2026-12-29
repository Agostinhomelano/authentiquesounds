import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../downloads/download_widgets.dart';
import '../downloads/downloads.dart';
import 'update.dart';

/// Annonce une nouvelle version. Ne prend aucune place s'il n'y en a pas.
class UpdatePanel extends ConsumerWidget {
  const UpdatePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(updateProvider);
    final release = update.release;
    if (release == null) return const SizedBox.shrink();
    final controller = ref.read(updateProvider.notifier);
    final size = formatSize(release.size);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Nouvelle version ${release.version}', style: title(21)),
            if (release.notes.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(release.notes, style: body(14, 400, AppColors.textSoft)),
            ],
            const SizedBox(height: 12),
            if (update.running) ...[
              Bar(update.received / release.size, height: 6),
              const SizedBox(height: 8),
              Text(
                update.arrived
                    ? 'Ouverture de l’installation…'
                    : '${formatSize(update.received)} sur $size',
                style: body(13, 500, AppColors.textSoft),
              ),
              const SizedBox(height: 12),
              AppButton('Arrêter', secondary: true, onPressed: controller.stop),
            ] else ...[
              if (update.problem case final problem?) ...[
                Text(problem, style: body(14, 500, AppColors.error)),
                const SizedBox(height: 10),
              ],
              AppButton(
                update.arrived
                    ? 'Installer'
                    : update.received > 0
                    ? 'Continuer · ${formatSize(release.size - update.received)}'
                    : 'Mettre à jour · $size',
                icon: 'dl',
                onPressed: controller.install,
              ),
              const SizedBox(height: 10),
              Text(
                'Android te demandera ton accord. La première fois, autorise '
                'Authentic Sounds à installer des applications. Tes chants et '
                'ton compte restent.',
                style: body(12.5, 400, AppColors.textSoft),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// La version installée, et un bouton pour demander s'il y en a une autre.
class VersionPanel extends ConsumerStatefulWidget {
  const VersionPanel({super.key});

  @override
  ConsumerState<VersionPanel> createState() => _VersionPanelState();
}

class _VersionPanelState extends ConsumerState<VersionPanel> {
  bool _busy = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    String message;
    try {
      await ref.read(updateProvider.notifier).check();
      message = ref.read(updateProvider).release == null
          ? 'Tu as la dernière version.'
          : 'Une nouvelle version est disponible.';
    } on ApiException catch (error) {
      message = error.message;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    showMessage(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final installed = ref.watch(updateProvider.select((u) => u.installed));
    if (installed == null) return const SizedBox.shrink();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Application', style: body(16, 700, AppColors.amber)),
          const SizedBox(height: 10),
          Text('Version $installed', style: body(15.5, 600)),
          const SizedBox(height: 12),
          AppButton(
            'Chercher une mise à jour',
            secondary: true,
            busy: _busy,
            onPressed: _check,
          ),
        ],
      ),
    );
  }
}
