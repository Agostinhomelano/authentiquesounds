import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../downloads/downloads.dart';
import '../update/update_panel.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  static const _limits = [
    500000000,
    1000000000,
    2000000000,
    5000000000,
    10000000000,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:wifiOnly, :limit, :used) = ref.watch(
      downloadsProvider.select(
        (q) => (wifiOnly: q.wifiOnly, limit: q.limit, used: q.used),
      ),
    );
    final downloads = ref.read(downloadsProvider.notifier);
    return AppPage(
      children: [
        BackHeader('Paramètres', onBack: () => goBack(context, '/profile')),
        const SizedBox(height: 18),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Téléchargements', style: body(16, 700, AppColors.amber)),
              const SizedBox(height: 10),
              MergeSemantics(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Wi-Fi uniquement', style: body(15.5, 600)),
                          Text(
                            wifiOnly
                                ? 'Économise le forfait mobile'
                                : 'Le forfait mobile peut servir à télécharger',
                            style: body(13, 400, AppColors.textSoft),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Switch(value: wifiOnly, onChanged: downloads.setWifiOnly),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SelectField<int>(
                'Espace maximal',
                value: limit,
                options: _limits,
                textOf: formatSize,
                onChanged: (bytes) => downloads.setLimit(bytes!),
                hint:
                    '${formatSize(used)} utilisés. Baisser la limite '
                    'n’efface aucun chant.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const UpdatePanel(),
        const VersionPanel(),
      ],
    );
  }
}
