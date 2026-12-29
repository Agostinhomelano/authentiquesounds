import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/session.dart';

class PasswordPage extends ConsumerStatefulWidget {
  const PasswordPage({super.key});

  @override
  ConsumerState<PasswordPage> createState() => _PasswordPageState();
}

class _PasswordPageState extends ConsumerState<PasswordPage> with FormSending {
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _again = TextEditingController();

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  void _save() {
    final missing = {
      if (_current.text.isEmpty) 'current_password': 'À remplir.',
      ...checkNewPassword(_password.text, _again.text),
    };
    if (missing.isNotEmpty) {
      refuse(missing);
      return;
    }
    submit(() async {
      await ref
          .read(sessionProvider.notifier)
          .changePassword(_current.text, _password.text);
      if (!mounted) return;
      showMessage(context, 'Mot de passe changé.');
      goBack(context, '/settings');
    });
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 14);
    return AppPage(
      bottom: AppButton(
        'Changer le mot de passe',
        busy: busy,
        onPressed: _save,
      ),
      children: [
        BackHeader(
          'Mon mot de passe',
          onBack: () => goBack(context, '/settings'),
        ),
        const SizedBox(height: 22),
        if (error != null) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 16),
        ],
        AppField(
          'Mot de passe actuel',
          _current,
          icon: 'lock',
          password: true,
          autofill: AutofillHints.password,
          error: fieldError('current_password'),
        ),
        gap,
        AppField(
          'Nouveau mot de passe',
          _password,
          icon: 'lock',
          password: true,
          placeholder: '8 caractères minimum',
          autofill: AutofillHints.newPassword,
          error: fieldError('password'),
        ),
        gap,
        AppField(
          'Confirmer le mot de passe',
          _again,
          icon: 'lock',
          password: true,
          placeholder: 'Écris-le une deuxième fois',
          autofill: AutofillHints.newPassword,
          error: fieldError('confirm'),
          onSubmitted: _save,
        ),
        const SizedBox(height: 18),
        const InfoPanel('Tu seras déconnecté de tes autres appareils.'),
      ],
    );
  }
}
