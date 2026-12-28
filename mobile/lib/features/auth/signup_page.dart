import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'login_page.dart';
import 'session.dart';

typedef Choice = ({String id, String name});

/// Listes de l'Église : champs, districts, bergeries, communautés, ministères.
final choicesProvider = FutureProvider.autoDispose.family<List<Choice>, String>(
  (ref, path) async {
    final uri = Uri.parse(path);
    final rows =
        await ref.watch(apiProvider).get(uri.path, uri.queryParameters) as List;
    return [
      for (final row in rows.cast<Map<String, dynamic>>())
        (
          id: row['id'] as String,
          name: (row['name'] ?? row['label']) as String,
        ),
    ];
  },
);

class SignupPage extends ConsumerStatefulWidget {
  const SignupPage({super.key});

  @override
  ConsumerState<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends ConsumerState<SignupPage> with FormSending {
  final _text = {
    for (final name in [
      'nom',
      'postnom',
      'prenom',
      'email',
      'phone',
      'password',
    ])
      name: TextEditingController(),
  };
  String? _sex;
  Choice? _ministry;
  Choice? _field;
  Choice? _district;
  Choice? _flock;
  Choice? _community;

  @override
  void dispose() {
    for (final controller in _text.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _send() {
    String value(String name) =>
        name == 'password' ? _text[name]!.text : _text[name]!.text.trim();
    final missing = {
      for (final name in ['nom', 'prenom', 'email', 'phone'])
        if (value(name).isEmpty) name: 'À remplir.',
      if (value('password').length < 8) 'password': '8 caractères minimum.',
      if (_sex == null) 'sex': 'Choisis Femme ou Homme.',
      if (_community == null) 'community': 'Choisis ta communauté.',
    };
    if (missing.isNotEmpty) {
      refuse(missing);
      return;
    }
    submit(() async {
      final sent = await ref.read(sessionProvider.notifier).register({
        for (final name in _text.keys) name: value(name),
        'sex': _sex,
        'community': _community!.id,
        if (_sex == 'M') 'ministry': _ministry?.id,
      });
      if (mounted) context.push('/code', extra: sent);
    });
  }

  Widget _input(
    String name,
    String label, {
    String? icon,
    String? hint,
    String? placeholder,
    String? autofill,
    TextInputType? keyboard,
    bool password = false,
    VoidCallback? onSubmitted,
  }) => AppField(
    label,
    _text[name]!,
    icon: icon,
    hint: hint,
    placeholder: placeholder,
    autofill: autofill,
    keyboard: keyboard,
    password: password,
    capitalization: icon == null
        ? TextCapitalization.words
        : TextCapitalization.none,
    error: fieldError(name),
    onSubmitted: onSubmitted,
  );

  /// `path` vide : il faut d'abord faire le choix précédent.
  Widget _select(
    String label,
    String? path,
    Choice? value,
    ValueChanged<Choice?> onChanged, {
    String placeholder = 'Choisir',
    String? noneLabel,
    String? hint,
    String? error,
  }) {
    final list = path == null ? null : ref.watch(choicesProvider(path));
    if (list != null && list.hasError) {
      return ErrorPanel(
        '$label : ${list.error}',
        onRetry: () => ref.invalidate(choicesProvider(path!)),
      );
    }
    return SelectField<Choice>(
      label,
      value: value,
      options: list?.value,
      textOf: (choice) => choice.name,
      onChanged: (choice) => setState(() => onChanged(choice)),
      placeholder: list != null && list.isLoading ? 'Chargement…' : placeholder,
      noneLabel: noneLabel,
      hint: hint,
      error: error,
    );
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 14);
    return AppPage(
      bottom: AppButton('Recevoir mon code', busy: busy, onPressed: _send),
      children: [
        BackHeader(
          'Créer mon compte',
          subtitle: 'Tu rejoins Authentic Sounds comme choriste.',
          onBack: () => goBack(context, '/intro'),
        ),
        const SizedBox(height: 22),
        if (error != null) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 16),
        ],
        Text('Identité', style: body(17, 700)),
        gap,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Expanded(child: _input('nom', 'Nom')),
            Expanded(child: _input('postnom', 'Postnom')),
          ],
        ),
        gap,
        _input('prenom', 'Prénom', autofill: AutofillHints.givenName),
        gap,
        Text('Sexe', style: body(13, 600, AppColors.textSoft)),
        const SizedBox(height: 6),
        Row(
          spacing: 8,
          children: [
            for (final (code, label) in [('F', 'Femme'), ('M', 'Homme')])
              Expanded(
                child: Semantics(
                  selected: _sex == code,
                  child: AppButton(
                    label,
                    secondary: _sex != code,
                    onPressed: () => setState(() {
                      _sex = code;
                      _ministry = null;
                    }),
                  ),
                ),
              ),
          ],
        ),
        if (fieldError('sex') case final message?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(message, style: body(12.5, 500, AppColors.error)),
          ),
        if (_sex == 'M') ...[
          gap,
          _select(
            'Ministère',
            'ministries/',
            _ministry,
            (choice) => _ministry = choice,
            noneLabel: 'Aucun ministère',
            error: fieldError('ministry'),
          ),
        ],
        const SizedBox(height: 22),
        Text('Mon Église', style: body(17, 700)),
        gap,
        _select('Champ apostolique', 'fields/', _field, (choice) {
          _field = choice;
          _district = _flock = _community = null;
        }),
        gap,
        _select(
          'District',
          _field == null ? null : 'districts/?field=${_field!.id}',
          _district,
          (choice) {
            _district = choice;
            _flock = _community = null;
          },
        ),
        gap,
        _select(
          'Bergerie (facultatif)',
          _district == null ? null : 'flocks/?district=${_district!.id}',
          _flock,
          (choice) {
            _flock = choice;
            _community = null;
          },
          noneLabel: 'Toutes les bergeries',
        ),
        gap,
        _select(
          'Communauté',
          _district == null
              ? null
              : 'communities/?district=${_district!.id}'
                    '${_flock == null ? '' : '&flock=${_flock!.id}'}',
          _community,
          (choice) => _community = choice,
          hint: _district == null
              ? 'Choisis d’abord ton district.'
              : 'Seules les communautés de ${_district!.name} sont proposées.',
          error: fieldError('community'),
        ),
        const SizedBox(height: 22),
        Text('Connexion', style: body(17, 700)),
        gap,
        _input(
          'email',
          'Adresse e-mail',
          icon: 'mail',
          keyboard: TextInputType.emailAddress,
          autofill: AutofillHints.email,
          hint: 'Un code gratuit y sera envoyé pour confirmer le compte.',
        ),
        gap,
        _input(
          'phone',
          'Téléphone',
          icon: 'phone',
          keyboard: TextInputType.phone,
          autofill: AutofillHints.telephoneNumber,
          placeholder: '0810 555 014',
        ),
        gap,
        _input(
          'password',
          'Mot de passe',
          icon: 'lock',
          password: true,
          placeholder: '8 caractères minimum',
          autofill: AutofillHints.newPassword,
          onSubmitted: _send,
        ),
        const SizedBox(height: 18),
        Text(
          'Le rôle de dirigeant est attribué par un administrateur.',
          textAlign: TextAlign.center,
          style: body(13, 400, AppColors.textSoft),
        ),
      ],
    );
  }
}
