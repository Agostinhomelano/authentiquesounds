import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider).member;
    if (member == null) {
      return AppPage(
        wood: 300,
        children: [
          const SizedBox(height: 40),
          const Center(child: Emblem(120)),
          const SizedBox(height: 24),
          Text(
            'Tu visites sans compte',
            textAlign: TextAlign.center,
            style: title(26),
          ),
          const SizedBox(height: 10),
          Text(
            'Crée un compte gratuit pour rejoindre ta communauté.',
            textAlign: TextAlign.center,
            style: body(15.5, 400, AppColors.textSoft),
          ),
          const SizedBox(height: 26),
          AppButton(
            'Créer mon compte',
            onPressed: () => openPage(context, '/signup'),
          ),
          const SizedBox(height: 10),
          AppButton(
            'Se connecter',
            secondary: true,
            onPressed: () => openPage(context, '/login'),
          ),
        ],
      );
    }
    final community = member.community;
    return AppPage(
      wood: 260,
      children: [
        const SizedBox(height: 24),
        Text(member.fullName, style: title(28)),
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerLeft, child: Pill(member.role)),
        const SizedBox(height: 28),
        Panel(
          child: Column(
            children: [
              _line('mail', 'E-mail', member.email),
              if (member.phone.isNotEmpty)
                _line('phone', 'Téléphone', member.phone),
              if (member.ministry != null)
                _line('user', 'Ministère', member.ministry!),
              if (community != null) ...[
                _line('church', 'Communauté', community['name'] as String),
                if (community['flock'] != null)
                  _line('users', 'Bergerie', community['flock'] as String),
                _line('pin', 'District', community['district'] as String),
                _line(
                  'globe',
                  'Champ apostolique',
                  community['field'] as String,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),
        AppButton(
          'Modifier mon compte',
          icon: 'edit',
          onPressed: () => openPage(context, '/account'),
        ),
        const SizedBox(height: 10),
        AppButton(
          'Playlists et activités',
          icon: 'list',
          secondary: true,
          onPressed: () => openPage(context, '/lists'),
        ),
        const SizedBox(height: 10),
        AppButton(
          'Téléchargements',
          icon: 'dl',
          secondary: true,
          onPressed: () => openPage(context, '/downloads'),
        ),
        const SizedBox(height: 10),
        AppButton(
          'Paramètres',
          icon: 'gear',
          secondary: true,
          onPressed: () => openPage(context, '/settings'),
        ),
        const SizedBox(height: 10),
        if (member.isAdministrator) ...[
          AppButton(
            'Structures de l’Église',
            icon: 'church',
            secondary: true,
            onPressed: () => openPage(context, '/structures'),
          ),
          const SizedBox(height: 10),
          AppButton(
            'Paroles corrigées',
            icon: 'text',
            secondary: true,
            onPressed: () => openPage(context, '/lyrics-changes'),
          ),
          const SizedBox(height: 10),
        ],
        AppButton(
          'Changer mon mot de passe',
          icon: 'lock',
          secondary: true,
          onPressed: () => openPage(context, '/account/password'),
        ),
        const SizedBox(height: 10),
        AppButton(
          'Se déconnecter',
          icon: 'out',
          secondary: true,
          onPressed: () => ref.read(sessionProvider.notifier).logout(),
        ),
      ],
    );
  }

  Widget _line(String icon, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        AppIcon(icon, size: 20, color: AppColors.honey),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: body(12.5, 500, AppColors.textSoft)),
              Text(value, style: body(15.5, 500)),
            ],
          ),
        ),
      ],
    ),
  );
}
