import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'login_page.dart';
import 'session.dart';

/// Code reçu par e-mail : confirme un compte, ou autorise un nouveau mot de passe.
class CodePage extends ConsumerStatefulWidget {
  const CodePage(this.sent, {super.key});

  final CodeSent sent;

  @override
  ConsumerState<CodePage> createState() => _CodePageState();
}

class _CodePageState extends ConsumerState<CodePage> with FormSending {
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _again = TextEditingController();
  late CodeSent _sent = widget.sent;
  late int _wait = _sent.retryAfter;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _countDown();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  void _countDown() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_wait <= 1) timer.cancel();
      setState(() => _wait = _wait > 0 ? _wait - 1 : 0);
    });
  }

  void _confirm() {
    final missing = {
      if (_code.text.length != 6) 'code': 'Écris les 6 chiffres reçus.',
      if (_sent.reset) ...checkNewPassword(_password.text, _again.text),
    };
    if (missing.isNotEmpty) {
      refuse(missing);
      return;
    }
    submit(() async {
      final session = ref.read(sessionProvider.notifier);
      if (!_sent.reset) {
        await session.confirmEmail(_sent, _code.text);
        return;
      }
      await session.confirmReset(_sent, _code.text, _password.text);
      if (!mounted) return;
      showMessage(context, 'Mot de passe changé. Connecte-toi.');
      context.go('/login');
    });
  }

  void _resend() => submit(() async {
    final sent = await ref.read(sessionProvider.notifier).resend(_sent);
    if (!mounted) return;
    setState(() {
      _sent = sent;
      _wait = sent.retryAfter;
      _code.clear();
    });
    _countDown();
    showMessage(context, 'Nouveau code envoyé.');
  });

  @override
  Widget build(BuildContext context) {
    final minutes = _wait ~/ 60;
    final seconds = '${_wait % 60}'.padLeft(2, '0');
    return AppPage(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Transform.translate(
            offset: const Offset(-12, 0),
            child: RoundButton(
              'back',
              'Retour',
              () => goBack(context, '/login'),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 72,
            height: 72,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.brown,
              borderRadius: BorderRadius.circular(22),
            ),
            child: const AppIcon('mail', size: 34, color: AppColors.amber),
          ),
        ),
        const SizedBox(height: 20),
        Text('Entre le code reçu', style: title(32)),
        const SizedBox(height: 12),
        Text(
          'Nous l’avons envoyé à ${_sent.email}. Il est valable 10 minutes.',
          style: body(15.5, 400, AppColors.textSoft),
        ),
        const SizedBox(height: 20),
        if (error != null && error!.fields.isEmpty) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 16),
        ],
        _CodeInput(_code, onDone: _sent.reset ? null : _confirm),
        if (fieldError('code') case final message?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(message, style: body(13, 500, AppColors.error)),
            ),
          ),
        if (_sent.reset) ...[
          const SizedBox(height: 20),
          AppField(
            'Nouveau mot de passe',
            _password,
            icon: 'lock',
            password: true,
            placeholder: '8 caractères minimum',
            autofill: AutofillHints.newPassword,
            error: fieldError('password'),
          ),
          const SizedBox(height: 14),
          AppField(
            'Confirmer le mot de passe',
            _again,
            icon: 'lock',
            password: true,
            placeholder: 'Écris-le une deuxième fois',
            autofill: AutofillHints.newPassword,
            error: fieldError('confirm'),
            onSubmitted: _confirm,
          ),
        ],
        const SizedBox(height: 20),
        AppButton(
          _sent.reset ? 'Changer le mot de passe' : 'Confirmer mon compte',
          busy: busy,
          onPressed: _confirm,
        ),
        const SizedBox(height: 12),
        Center(
          child: _wait > 0
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Rien reçu ? Nouvel envoi dans $minutes:$seconds',
                    style: body(14.5, 500, AppColors.textSoft),
                  ),
                )
              : LinkButton('Renvoyer un code', busy ? null : _resend),
        ),
        const SizedBox(height: 12),
        const InfoPanel('Pense à regarder dans les courriers indésirables.'),
      ],
    );
  }
}

/// Six cases, mais un seul champ : coller le code ou l'écrire marche pareil.
class _CodeInput extends StatelessWidget {
  const _CodeInput(this.controller, {this.onDone});

  final TextEditingController controller;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          child: ValueListenableBuilder(
            valueListenable: controller,
            builder: (context, value, _) => Row(
              spacing: 8,
              children: [
                for (var i = 0; i < 6; i++)
                  Expanded(
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          width: 1.5,
                          color: i == value.text.length
                              ? AppColors.amber
                              : AppColors.line,
                        ),
                      ),
                      child: Text(
                        i < value.text.length ? value.text[i] : '',
                        style: body(24, 700),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Semantics(
          label: 'Code à 6 chiffres',
          child: TextField(
            controller: controller,
            autofocus: true,
            showCursor: false,
            enableInteractiveSelection: false,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            style: const TextStyle(color: Colors.transparent, fontSize: 24),
            decoration: const InputDecoration(border: InputBorder.none),
            onChanged: (value) {
              if (value.length == 6) onDone?.call();
            },
          ),
        ),
      ],
    ),
  );
}
