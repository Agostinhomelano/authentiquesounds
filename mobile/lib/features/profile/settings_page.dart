import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../downloads/downloads.dart';
import '../lists/reminders.dart';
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
    final member = ref.watch(sessionProvider).member;
    final downloads = ref.read(downloadsProvider.notifier);
    return AppPage(
      children: [
        BackHeader('Paramètres', onBack: () => goBack(context)),
        const SizedBox(height: 18),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Téléchargements', style: body(16, 700, AppColors.amber)),
              const SizedBox(height: 10),
              // Un navigateur ne dit pas s'il passe par le Wi-Fi.
              if (!kIsWeb) ...[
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
                                  ? 'Les données mobiles ne sont pas utilisées'
                                  : 'Wi-Fi et données mobiles autorisés',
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
              ],
              SelectField<int>(
                'Espace maximal',
                value: limit,
                options: _limits,
                textOf: formatSize,
                onChanged: (bytes) => downloads.setLimit(bytes!),
                hint: '${formatSize(used)} utilisés',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (member != null && ref.watch(deviceProvider).canStore) ...[
          const _Reminders(),
          const SizedBox(height: 18),
        ],
        if (member != null) ...[
          _Links('Compte', [
            if (ref.watch(sessionProvider).expired)
              ('user', 'Se reconnecter', () => openPage(context, '/login')),
            (
              'lock',
              'Changer mon mot de passe',
              () => openPage(context, '/account/password'),
            ),
            (
              'out',
              'Se déconnecter',
              () async {
                await ref.read(sessionProvider.notifier).logout();
                if (context.mounted) context.go('/home');
              },
            ),
          ]),
          const SizedBox(height: 18),
        ],
        if (member != null && member.canPublish) ...[
          _Links(member.isAdministrator ? 'Administration' : 'Direction', [
            (
              'users',
              'Demandes des choristes',
              () => openPage(context, '/requests'),
            ),
            if (member.isAdministrator) ...[
              ('user', 'Membres et rôles', () => openPage(context, '/members')),
              (
                'church',
                'Structures de l’Église',
                () => openPage(context, '/structures'),
              ),
              (
                'text',
                'Paroles corrigées',
                () => openPage(context, '/lyrics-changes'),
              ),
              ('flag', 'Signalements', () => openPage(context, '/reports')),
              ('merge', 'Doublons', () => openPage(context, '/duplicates')),
              ('trash', 'Corbeille', () => openPage(context, '/trash')),
            ],
          ]),
          const SizedBox(height: 18),
        ],
        const UpdatePanel(),
        const VersionPanel(),
      ],
    );
  }
}

class _Reminders extends ConsumerWidget {
  const _Reminders();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final choice = ref.watch(remindersProvider);
    final reminders = ref.read(remindersProvider.notifier);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Rappels d’événements', style: body(16, 700, AppColors.amber)),
          const SizedBox(height: 6),
          for (final (label, on, change) in [
            ('La veille à 18 h', choice.eve, reminders.setEve),
            ('Le matin à 7 h', choice.morning, reminders.setMorning),
          ])
            MergeSemantics(
              child: Row(
                children: [
                  Expanded(child: Text(label, style: body(15.5, 600))),
                  Switch(value: on, onChanged: change),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Un groupe de lignes à toucher.
class _Links extends StatelessWidget {
  const _Links(this.name, this.lines);

  final String name;
  final List<(String icon, String label, VoidCallback onTap)> lines;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: body(16, 700, AppColors.amber)),
        const SizedBox(height: 4),
        for (final (icon, label, onTap) in lines)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                spacing: 13,
                children: [
                  AppIcon(icon, size: 20, color: AppColors.honey),
                  Expanded(child: Text(label, style: body(15.5, 500))),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
