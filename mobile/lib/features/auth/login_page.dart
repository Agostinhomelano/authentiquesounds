import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'session.dart';

/// Envoi d'un formulaire : attente, message d'erreur et erreurs par champ.
mixin FormSending<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  ApiException? error;

  String? fieldError(String name) => error?.fields[name];

  Future<void> submit(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on ApiException catch (caught) {
      if (mounted) setState(() => error = caught);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void refuse(Map<String, String> fields) => setState(
    () => error = ApiException(
      'Certaines informations sont à corriger.',
      status: 400,
      fields: fields,
    ),
  );
}

/// Règles d'un nouveau mot de passe, écrit deux fois.
Map<String, String> checkNewPassword(String password, String again) => {
  if (password.length < 8)
    'password': '8 caractères minimum.'
  else if (password != again)
    'confirm': 'Les deux mots de passe sont différents.',
};

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> with FormSending {
  late final _email = TextEditingController(
    text: ref.read(sessionProvider).member?.email,
  );
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _login() {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      refuse({
        if (_email.text.trim().isEmpty) 'email': 'Écris ton adresse e-mail.',
        if (_password.text.isEmpty) 'password': 'Écris ton mot de passe.',
      });
      return;
    }
    submit(() async {
      final sent = await ref
          .read(sessionProvider.notifier)
          .login(_email.text.trim(), _password.text);
      TextInput.finishAutofillContext();
      // Une fois connecté, le routeur ouvre l'accueil tout seul.
      if (sent != null && mounted) context.push('/code', extra: sent);
    });
  }

  @override
  Widget build(BuildContext context) => AppPage(
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: Transform.translate(
          offset: const Offset(-12, 0),
          child: RoundButton('back', 'Retour', () => goBack(context)),
        ),
      ),
      const SizedBox(height: 14),
      const Align(alignment: Alignment.centerLeft, child: Emblem(76)),
      const SizedBox(height: 14),
      Text('Bon retour parmi nous', style: title(32)),
      const SizedBox(height: 14),
      Text(
        'Connecte-toi pour retrouver tes chants.',
        style: body(15.5, 400, AppColors.textSoft),
      ),
      const SizedBox(height: 24),
      if (error != null) ...[
        ErrorPanel(error!.message),
        const SizedBox(height: 16),
      ],
      AutofillGroup(
        child: Column(
          children: [
            AppField(
              'Adresse e-mail',
              _email,
              icon: 'mail',
              keyboard: TextInputType.emailAddress,
              autofill: AutofillHints.email,
              error: fieldError('email'),
            ),
            const SizedBox(height: 16),
            AppField(
              'Mot de passe',
              _password,
              icon: 'lock',
              password: true,
              autofill: AutofillHints.password,
              error: fieldError('password'),
              onSubmitted: _login,
            ),
          ],
        ),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: LinkButton(
          'Mot de passe oublié ?',
          () => context.push('/reset'),
        ),
      ),
      const SizedBox(height: 12),
      AppButton('Se connecter', busy: busy, onPressed: _login),
      const SizedBox(height: 28),
      Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Pas encore de compte ?',
            style: body(14.5, 400, AppColors.textSoft),
          ),
          LinkButton(
            'Créer un compte',
            () => context.pushReplacement('/signup'),
          ),
        ],
      ),
    ],
  );
}

/// Mot de passe oublié : l'adresse d'abord, puis le code et le nouveau mot de passe.
class ResetPage extends ConsumerStatefulWidget {
  const ResetPage({super.key});

  @override
  ConsumerState<ResetPage> createState() => _ResetPageState();
}

class _ResetPageState extends ConsumerState<ResetPage> with FormSending {
  final _email = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _send() {
    if (_email.text.trim().isEmpty) {
      refuse({'email': 'Écris ton adresse e-mail.'});
      return;
    }
    submit(() async {
      final sent = await ref
          .read(sessionProvider.notifier)
          .askReset(_email.text.trim());
      if (mounted) context.push('/code', extra: sent);
    });
  }

  @override
  Widget build(BuildContext context) => AppPage(
    children: [
      BackHeader(
        'Mot de passe oublié',
        onBack: () => goBack(context, '/login'),
        subtitle: 'Reçois un code par e-mail pour en choisir un nouveau.',
      ),
      const SizedBox(height: 24),
      if (error != null) ...[
        ErrorPanel(error!.message),
        const SizedBox(height: 16),
      ],
      AppField(
        'Adresse e-mail',
        _email,
        icon: 'mail',
        keyboard: TextInputType.emailAddress,
        autofill: AutofillHints.email,
        error: fieldError('email'),
        onSubmitted: _send,
      ),
      const SizedBox(height: 20),
      AppButton('Recevoir un code', busy: busy, onPressed: _send),
    ],
  );
}
