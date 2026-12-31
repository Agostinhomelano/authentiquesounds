import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/member_fields.dart';
import '../auth/session.dart';
import '../people/leader_requests.dart';
import '../people/portrait.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider).member;
    if (member == null) {
      return AppPage(
        wood: 300,
        children: [
          BackHeader('Mon profil', onBack: () => goBack(context)),
          const SizedBox(height: 24),
          const Center(child: Emblem(120)),
          const SizedBox(height: 24),
          Text('Bienvenue', textAlign: TextAlign.center, style: title(26)),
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
      onRefresh: () async {
        ref.invalidate(myRequestProvider);
        try {
          await ref.read(sessionProvider.notifier).refreshMember();
        } on ApiException catch (error) {
          if (context.mounted) showMessage(context, error.message);
        }
      },
      children: [
        BackHeader('Mon profil', onBack: () => goBack(context)),
        const SizedBox(height: 20),
        Row(
          children: [
            Portrait(member.fullName, member.photo, size: 92),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(member.fullName, style: title(25)),
                  const SizedBox(height: 8),
                  Pill(member.roleAndPlace),
                  LinkButton(
                    member.photo == null
                        ? 'Ajouter ma photo'
                        : 'Changer ma photo',
                    () => changePhoto(context),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Panel(
          child: Column(
            children: [
              _line('mail', 'E-mail', member.email),
              if (member.phone.isNotEmpty)
                _line('phone', 'Téléphone', member.phone),
              if (voiceNames[member.voice] case final voice?)
                _line('audio', 'Voix', voice),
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
        if (!member.canPublish) const MyRequestPanel(),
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
