import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'login_page.dart';
import 'member_fields.dart';
import 'session.dart';

class SignupPage extends ConsumerStatefulWidget {
  const SignupPage({super.key});

  @override
  ConsumerState<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends ConsumerState<SignupPage>
    with FormSending, MemberFields {
  bool _leader = false;

  void _send() {
    final missing = {
      for (final name in ['nom', 'prenom', 'email', 'phone'])
        if (valueOf(name).isEmpty) name: 'À remplir.',
      ...checkNewPassword(valueOf('password'), valueOf('confirm')),
      if (sex == null) 'sex': 'Choisis Femme ou Homme.',
      if (voice.isEmpty) 'voice': 'Choisis ta voix.',
      if (community == null) 'community': 'Choisis ta communauté.',
    };
    if (missing.isNotEmpty) {
      refuse(missing);
      return;
    }
    submit(() async {
      final sent = await ref.read(sessionProvider.notifier).register({
        for (final name in text.keys)
          if (name != 'confirm') name: valueOf(name),
        'sex': sex,
        'voice': voice,
        'community': community!.id,
        if (sex == 'M') 'ministry': ministry?.id,
        if (_leader) 'leader_request': true,
      });
      if (mounted) context.push('/code', extra: sent);
    });
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 14);
    return AppPage(
      bottom: AppButton('Recevoir mon code', busy: busy, onPressed: _send),
      children: [
        BackHeader(
          'Créer mon compte',
          subtitle: 'Rejoins les choristes d’Authentic Sounds.',
          onBack: () => goBack(context, '/intro'),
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
        const SizedBox(height: 22),
        Text('Mon Église', style: body(17, 700)),
        gap,
        ...churchFields(),
        gap,
        MergeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Demander à être dirigeant', style: body(15.5, 600)),
                    Text(
                      'Tu commences comme choriste. Les dirigeants verront ton profil, avec ton téléphone et ton e-mail, pour te répondre.',
                      style: body(13, 400, AppColors.textSoft),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(
                value: _leader,
                onChanged: (value) => setState(() => _leader = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Text('Connexion', style: body(17, 700)),
        gap,
        input(
          'email',
          'Adresse e-mail',
          icon: 'mail',
          keyboard: TextInputType.emailAddress,
          autofill: AutofillHints.email,
          hint: 'Tu y recevras un code de confirmation.',
        ),
        gap,
        phoneField(),
        gap,
        input(
          'password',
          'Mot de passe',
          icon: 'lock',
          password: true,
          placeholder: '8 caractères minimum',
          autofill: AutofillHints.newPassword,
        ),
        gap,
        input(
          'confirm',
          'Confirmer le mot de passe',
          icon: 'lock',
          password: true,
          placeholder: 'Écris-le une deuxième fois',
          autofill: AutofillHints.newPassword,
          onSubmitted: _send,
        ),
      ],
    );
  }
}
