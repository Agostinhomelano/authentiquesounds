import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/member_fields.dart';
import '../auth/session.dart';

class EditProfilePage extends ConsumerStatefulWidget {
  const EditProfilePage({super.key});

  @override
  ConsumerState<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends ConsumerState<EditProfilePage>
    with FormSending, MemberFields {
  static const _names = ['nom', 'postnom', 'prenom', 'phone'];
  late final Map<String, dynamic> _before;

  @override
  void initState() {
    super.initState();
    _before = ref.read(sessionProvider).member!.json;
    for (final name in _names) {
      text[name]!.text = _before[name] as String? ?? '';
    }
    sex = _before['sex'] as String?;
    voice = _before['voice'] as String? ?? '';
    final job = _before['ministry'] as Map<String, dynamic>?;
    if (job != null) {
      ministry = (id: job['id'] as String, name: job['label'] as String);
    }
    final place = _before['community'] as Map<String, dynamic>?;
    if (place != null) {
      Choice? parent(String name) => place['${name}_id'] == null
          ? null
          : (id: place['${name}_id'] as String, name: place[name] as String);
      field = parent('field');
      district = parent('district');
      flock = parent('flock');
      community = (id: place['id'] as String, name: place['name'] as String);
    }
  }

  void _save() {
    final oldCommunity = (_before['community'] as Map?)?['id'];
    final oldMinistry = (_before['ministry'] as Map?)?['id'];
    final missing = {
      for (final name in ['nom', 'prenom'])
        if (valueOf(name).isEmpty) name: 'À remplir.',
      if (valueOf('phone').isEmpty && _before['phone'] != '')
        'phone': 'À remplir.',
      if (community == null && oldCommunity != null)
        'community': 'Choisis ta communauté.',
    };
    if (missing.isNotEmpty) {
      refuse(missing);
      return;
    }
    final changes = <String, dynamic>{
      for (final name in _names)
        if (valueOf(name) != (_before[name] ?? '')) name: valueOf(name),
      if (sex != _before['sex']) 'sex': sex,
      if (voice != (_before['voice'] ?? '')) 'voice': voice,
      if (community?.id != oldCommunity) 'community': community?.id,
      if (sex == 'M' && ministry?.id != oldMinistry) 'ministry': ministry?.id,
    };
    submit(() async {
      if (changes.isNotEmpty) {
        await ref.read(sessionProvider.notifier).updateMember(changes);
      }
      if (!mounted) return;
      showMessage(
        context,
        changes.isEmpty ? 'Aucune modification.' : 'Compte mis à jour.',
      );
      goBack(context, '/profile');
    });
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 14);
    return AppPage(
      bottom: AppButton('Enregistrer', busy: busy, onPressed: _save),
      children: [
        BackHeader(
          'Modifier mon compte',
          onBack: () => goBack(context, '/profile'),
        ),
        const SizedBox(height: 22),
        if (error != null) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 16),
        ],
        Text('Identité', style: body(17, 700)),
        gap,
        ...identityFields(),
        gap,
        voiceField(),
        gap,
        phoneField(),
        const SizedBox(height: 22),
        Text('Mon Église', style: body(17, 700)),
        gap,
        ...churchFields(),
        const SizedBox(height: 18),
        const InfoPanel('L’adresse e-mail et le rôle ne sont pas modifiables.'),
      ],
    );
  }
}
