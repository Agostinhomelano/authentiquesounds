import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'login_page.dart';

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

const voiceNames = {
  'S': 'Soprano',
  'A': 'Alto',
  'T': 'Ténor',
  'B': 'Basse',
  'X': 'Je ne sais pas',
};

class VoiceChoices extends StatelessWidget {
  const VoiceChoices(this.chosen, this.onChoose, {super.key});

  final String chosen;
  final ValueChanged<String> onChoose;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final MapEntry(key: code, value: name) in voiceNames.entries)
        ChoiceButton(name, chosen == code, () => onChoose(code)),
    ],
  );
}

/// Champs communs à l'inscription et à la modification du compte.
mixin MemberFields<T extends ConsumerStatefulWidget> on FormSending<T> {
  static const _gap = SizedBox(height: 14);

  final text = {
    for (final name in [
      'nom',
      'postnom',
      'prenom',
      'email',
      'phone',
      'password',
      'confirm',
    ])
      name: TextEditingController(),
  };
  String? sex;
  String voice = '';
  Choice? ministry;
  Choice? field;
  Choice? district;
  Choice? flock;
  Choice? community;

  @override
  void dispose() {
    for (final controller in text.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Les espaces comptent dans un mot de passe, pas ailleurs.
  String valueOf(String name) => name == 'password' || name == 'confirm'
      ? text[name]!.text
      : text[name]!.text.trim();

  Widget input(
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
    text[name]!,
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
  Widget select(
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

  List<Widget> identityFields() => [
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Expanded(child: input('nom', 'Nom')),
        Expanded(child: input('postnom', 'Postnom')),
      ],
    ),
    _gap,
    input('prenom', 'Prénom', autofill: AutofillHints.givenName),
    _gap,
    Text('Sexe', style: body(13, 600, AppColors.textSoft)),
    const SizedBox(height: 6),
    Row(
      spacing: 8,
      children: [
        for (final (code, label) in [('F', 'Femme'), ('M', 'Homme')])
          Expanded(
            child: Semantics(
              selected: sex == code,
              child: AppButton(
                label,
                secondary: sex != code,
                onPressed: () => setState(() {
                  sex = code;
                  ministry = null;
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
    if (sex == 'M') ...[
      _gap,
      select(
        'Ministère',
        'ministries/',
        ministry,
        (choice) => ministry = choice,
        noneLabel: 'Aucun ministère',
        error: fieldError('ministry'),
      ),
    ],
  ];

  /// Sert à proposer des chants. Le membre peut changer quand il veut.
  Widget voiceField() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Ma voix', style: body(13, 600, AppColors.textSoft)),
      const SizedBox(height: 6),
      VoiceChoices(voice, (code) => setState(() => voice = code)),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: fieldError('voice') == null
            ? Text(
                'Pour te proposer des chants selon ta voix.',
                style: body(12.5, 400, AppColors.textSoft),
              )
            : Text(
                fieldError('voice')!,
                style: body(12.5, 500, AppColors.error),
              ),
      ),
    ],
  );

  /// Certains districts n'ont que des communautés : rien à demander alors.
  bool get _withoutFlock =>
      flock == null &&
      district != null &&
      (ref
              .watch(choicesProvider('flocks/?district=${district!.id}'))
              .value
              ?.isEmpty ??
          false);

  List<Widget> churchFields() => [
    select('Champ apostolique', 'fields/', field, (choice) {
      field = choice;
      district = flock = community = null;
    }),
    _gap,
    select(
      'District',
      field == null ? null : 'districts/?field=${field!.id}',
      district,
      (choice) {
        district = choice;
        flock = community = null;
      },
    ),
    if (!_withoutFlock) ...[
      _gap,
      select(
        'Bergerie (facultatif)',
        district == null ? null : 'flocks/?district=${district!.id}',
        flock,
        (choice) {
          flock = choice;
          community = null;
        },
      ),
    ],
    _gap,
    select(
      'Communauté',
      district == null
          ? null
          : 'communities/?district=${district!.id}'
                '${flock == null ? '' : '&flock=${flock!.id}'}',
      community,
      (choice) => community = choice,
      hint: district == null
          ? 'Choisis d’abord ton district.'
          : 'Seules les communautés de ${district!.name} sont proposées.',
      error: fieldError('community'),
    ),
  ];

  Widget phoneField() => input(
    'phone',
    'Téléphone',
    icon: 'phone',
    keyboard: TextInputType.phone,
    autofill: AutofillHints.telephoneNumber,
    placeholder: '0810 555 014',
  );
}
