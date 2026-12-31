import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/member_fields.dart';
import '../auth/session.dart';
import '../library/work_widgets.dart';
import '../lists/lists.dart';
import 'portrait.dart';

typedef Json = Map<String, dynamic>;

/// Ma dernière demande pour devenir dirigeant, ou rien.
final myRequestProvider = FutureProvider.autoDispose<Json?>((ref) async {
  final id = ref.watch(sessionProvider.select((s) => s.member?.id));
  if (id == null) return null;
  final request = await ref.watch(apiProvider).get('me/leader-request/');
  if (!ref.mounted || request == null) return null;
  if (request['status'] == 'ACCEPTED' &&
      ref.read(sessionProvider).member?.canPublish == false) {
    // Acceptée depuis la dernière ouverture : le rôle a changé.
    await ref.read(sessionProvider.notifier).refreshMember();
  }
  return request as Json;
});

/// Les demandes auxquelles je peux répondre, et leur nombre total.
final leaderRequestsProvider =
    FutureProvider.autoDispose<({List<Json> rows, int count})>((ref) async {
      final allowed = ref.watch(
        sessionProvider.select((s) => s.member?.canPublish ?? false),
      );
      if (!allowed) return (rows: const <Json>[], count: 0);
      final json = await ref.watch(apiProvider).get('leader-requests/') as Json;
      return (
        rows: (json['results'] as List).cast<Json>(),
        count: json['count'] as int,
      );
    });

/// La fiche complète de la personne. Django ne la donne qu'à ceux qui peuvent
/// répondre, et seulement tant que la demande attend.
final _applicantProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async =>
      await ref.watch(apiProvider).get('leader-requests/$id/') as Json,
);

/// « 29 décembre 2026 »
String _longDay(Object? date) =>
    writeDay(DateTime.parse(date! as String).toLocal());

Future<T?> _sheet<T>(BuildContext context, Widget child) =>
    showModalBottomSheet<T>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: child,
        ),
      ),
    );

/// Dans le profil d'un choriste : demander, et suivre sa demande.
class MyRequestPanel extends ConsumerStatefulWidget {
  const MyRequestPanel({super.key});

  @override
  ConsumerState<MyRequestPanel> createState() => _MyRequestPanelState();
}

class _MyRequestPanelState extends ConsumerState<MyRequestPanel>
    with FormSending {
  Future<void> _cancel() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Abandonner ta demande ?', style: title(21)),
        content: Text(
          'Les dirigeants ne la verront plus, ni ton profil. Tu pourras en '
          'refaire une plus tard.',
          style: body(14.5, 400, AppColors.textSoft),
        ),
        actions: [
          LinkButton('Garder', () => Navigator.pop(context, false)),
          LinkButton('Abandonner', () => Navigator.pop(context, true)),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    submit(() async {
      await ref.read(apiProvider).delete('me/leader-request/');
      ref.invalidate(myRequestProvider);
      // Un dirigeant a pu répondre juste avant : on montre ce qui est vrai.
      final last = await ref.read(myRequestProvider.future);
      if (!mounted) return;
      showMessage(
        context,
        last?['status'] == 'CANCELLED'
            ? 'Demande abandonnée.'
            : 'Un dirigeant a déjà répondu à ta demande.',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final answer = ref.watch(myRequestProvider);
    // Sans réseau, rien à montrer : la demande ne peut pas partir.
    if (!answer.hasValue) return const SizedBox.shrink();
    final request = answer.value;
    final waiting = request?['status'] == 'PENDING';
    final refused = request?['status'] == 'REFUSED';
    final reason = request?['reason'] as String? ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Devenir dirigeant', style: body(16, 700, AppColors.amber)),
            const SizedBox(height: 6),
            Text(
              waiting
                  ? 'Ta demande est envoyée. Tu restes choriste en attendant la réponse.'
                  : refused
                  ? 'Ta demande n’a pas été acceptée.'
                        '${reason.isEmpty ? '' : '\nMotif : $reason'}'
                  : 'Un dirigeant ajoute des chants et prépare les événements.',
              style: body(14.5, 400, AppColors.textSoft),
            ),
            if (error != null) ...[
              const SizedBox(height: 12),
              ErrorPanel(error!.message),
            ],
            const SizedBox(height: 14),
            if (waiting)
              AppButton(
                'Abandonner ma demande',
                icon: 'x',
                secondary: true,
                busy: busy,
                onPressed: _cancel,
              )
            else
              AppButton(
                refused ? 'Refaire une demande' : 'Demander à être dirigeant',
                secondary: true,
                onPressed: () => _sheet<void>(context, const _AskSheet()),
              ),
          ],
        ),
      ),
    );
  }
}

class _AskSheet extends ConsumerStatefulWidget {
  const _AskSheet();

  @override
  ConsumerState<_AskSheet> createState() => _AskSheetState();
}

class _AskSheetState extends ConsumerState<_AskSheet> with FormSending {
  final _message = TextEditingController();

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  void _send() => submit(() async {
    await ref.read(apiProvider).post('me/leader-request/', {
      'message': _message.text.trim(),
    });
    ref.invalidate(myRequestProvider);
    if (!mounted) return;
    showMessage(context, 'Demande envoyée.');
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('Demander à être dirigeant', style: title(22)),
      const SizedBox(height: 6),
      Text(
        'Les dirigeants de ta communauté, de ta bergerie et de ton district '
        'recevront ta demande et verront ton profil, avec ton téléphone et ton '
        'e-mail.',
        style: body(14, 400, AppColors.textSoft),
      ),
      const SizedBox(height: 16),
      if (error != null) ...[
        ErrorPanel(
          fieldError('message') ??
              fieldError('non_field_errors') ??
              error!.message,
        ),
        const SizedBox(height: 14),
      ],
      AppField(
        'Message (facultatif)',
        _message,
        placeholder: 'Ce que tu fais dans la chorale',
        capitalization: TextCapitalization.sentences,
        lines: 3,
      ),
      const SizedBox(height: 18),
      AppButton('Envoyer ma demande', busy: busy, onPressed: _send),
    ],
  );
}

/// Sur l'accueil : les demandes à examiner, ou la sienne tant qu'elle attend.
class RequestsNotice extends ConsumerWidget {
  const RequestsNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(leaderRequestsProvider).value?.count ?? 0;
    final choriste = ref.watch(
      sessionProvider.select((s) => s.member?.canPublish == false),
    );
    if (choriste &&
        ref.watch(myRequestProvider).value?['status'] == 'PENDING') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: AppButton(
          'Ma demande de dirigeant est en attente',
          icon: 'users',
          secondary: true,
          onPressed: () => openPage(context, '/profile'),
        ),
      );
    }
    if (count == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: AppButton(
        count == 1 ? '1 demande à examiner' : '$count demandes à examiner',
        icon: 'users',
        secondary: true,
        onPressed: () => openPage(context, '/requests'),
      ),
    );
  }
}

/// Les choristes qui demandent à être dirigeants.
class RequestsPage extends ConsumerWidget {
  const RequestsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(leaderRequestsProvider);
    final data = list.value;
    return AppPage(
      onRefresh: () async {
        try {
          ref.invalidate(leaderRequestsProvider);
          await ref.read(leaderRequestsProvider.future);
        } on ApiException {
          // La page montre déjà l'erreur.
        }
      },
      children: [
        BackHeader('Demandes', onBack: () => goBack(context, '/settings')),
        const SizedBox(height: 18),
        if (list.hasError && !list.isLoading)
          ErrorPanel(
            '${list.error}',
            onRetry: () => ref.invalidate(leaderRequestsProvider),
          )
        else if (data == null)
          const LoadingRows()
        else if (data.rows.isEmpty)
          Text(
            'Aucune demande en attente.',
            style: body(15, 400, AppColors.textSoft),
          )
        else ...[
          for (final row in data.rows)
            PersonLine(
              row['name'] as String,
              row['photo'] as String?,
              [row['community'], row['district']].nonNulls.join(' · '),
              () => _sheet<void>(context, _AnswerSheet(row)),
            ),
          if (data.count > data.rows.length)
            Text(
              'Les autres demandes apparaîtront après celles-ci.',
              style: body(13.5, 400, AppColors.textSoft),
            ),
        ],
      ],
    );
  }
}

/// Une personne dans une liste.
class PersonLine extends StatelessWidget {
  const PersonLine(this.name, this.photo, this.detail, this.onTap, {super.key});

  final String name;
  final String? photo;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Portrait(name, photo),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: body(15.5, 600)),
                    if (detail.isNotEmpty)
                      Text(detail, style: body(13, 400, AppColors.textSoft)),
                  ],
                ),
              ),
              const AppIcon('right', size: 17, color: AppColors.textSoft),
            ],
          ),
        ),
      ),
    ),
  );
}

class _AnswerSheet extends ConsumerStatefulWidget {
  const _AnswerSheet(this.row);

  final Json row;

  @override
  ConsumerState<_AnswerSheet> createState() => _AnswerSheetState();
}

class _AnswerSheetState extends ConsumerState<_AnswerSheet> with FormSending {
  final _reason = TextEditingController();

  /// Le choix, puis « Valider ».
  bool? _accept;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _save() => submit(() async {
    final accept = _accept!;
    try {
      await ref.read(apiProvider).post(
        'leader-requests/${widget.row['id']}/'
        '${accept ? 'accept' : 'refuse'}/',
        {if (!accept) 'reason': _reason.text.trim()},
      );
    } finally {
      // Un autre dirigeant a peut-être répondu entre-temps.
      if (mounted) ref.invalidate(leaderRequestsProvider);
    }
    if (!mounted) return;
    showMessage(context, accept ? 'Demande acceptée.' : 'Demande refusée.');
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final message = row['message'] as String;
    final id = row['id'] as String;
    final sheet = ref.watch(_applicantProvider(id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Portrait(
            row['name'] as String,
            row['photo'] as String?,
            size: 120,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          row['name'] as String,
          textAlign: TextAlign.center,
          style: title(24),
        ),
        const SizedBox(height: 4),
        Text(
          'Demande à être dirigeant',
          textAlign: TextAlign.center,
          style: body(14, 500, AppColors.textSoft),
        ),
        const SizedBox(height: 16),
        if (message.isNotEmpty) ...[
          Text('« $message »', style: body(15, 500)),
          const SizedBox(height: 14),
        ],
        if (sheet.value case final sheet?)
          _Applicant(sheet)
        else if (sheet.hasError && !sheet.isLoading)
          ErrorPanel(
            '${sheet.error}',
            onRetry: () => ref.invalidate(_applicantProvider(id)),
          )
        else
          const Padding(padding: EdgeInsets.all(24), child: SoundLoader()),
        const SizedBox(height: 16),
        if (error != null) ...[
          ErrorPanel(fieldError('non_field_errors') ?? error!.message),
          const SizedBox(height: 14),
        ],
        ChoiceStrip([
          for (final (value, label) in [(true, 'Accepter'), (false, 'Refuser')])
            ChoiceButton(
              label,
              _accept == value,
              () => setState(() => _accept = value),
            ),
        ]),
        if (_accept == false) ...[
          const SizedBox(height: 14),
          AppField(
            'Motif (facultatif)',
            _reason,
            hint: 'La personne pourra le lire.',
            capitalization: TextCapitalization.sentences,
            error: fieldError('reason'),
          ),
        ],
        const SizedBox(height: 18),
        AppButton(
          'Valider',
          busy: busy,
          // On répond après avoir vu qui est la personne.
          onPressed: _accept == null || !sheet.hasValue ? null : _save,
        ),
      ],
    );
  }
}

/// Ce que la personne a déclaré à l'inscription. Une information absente se
/// voit aussi : elle peut poser question.
class _Applicant extends StatelessWidget {
  const _Applicant(this.sheet);

  final Json sheet;

  static const _answers = {'REFUSED': 'refusée', 'ACCEPTED': 'acceptée'};

  @override
  Widget build(BuildContext context) {
    final person = Member(sheet['user'] as Json);
    final json = person.json;
    final place = person.community;
    final past = (sheet['past'] as List).cast<Json>();
    return Panel(
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            for (final (label, value) in [
              ('Nom', json['nom']),
              ('Postnom', json['postnom']),
              ('Prénom', json['prenom']),
              ('Sexe', json['sex'] == 'F' ? 'Femme' : 'Homme'),
              ('Téléphone', person.phone),
              ('E-mail confirmé', person.email),
              (
                'Voix',
                person.voice == 'X'
                    ? 'Ne sait pas encore'
                    : voiceNames[person.voice],
              ),
              if (json['sex'] == 'M') ('Ministère', person.ministry ?? 'Aucun'),
              ('Communauté', place?['name']),
              ('Bergerie', place?['flock'] ?? 'Aucune'),
              ('District', place?['district']),
              ('Champ apostolique', place?['field']),
              ('Inscription', _longDay(json['created_at'])),
              ('Demande envoyée', _longDay(sheet['created_at'])),
            ])
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 128,
                    child: Text(
                      label,
                      style: body(13.5, 500, AppColors.textSoft),
                    ),
                  ),
                  Expanded(
                    child: value == null || value == ''
                        ? Text(
                            'Non renseigné',
                            style: body(14.5, 500, AppColors.error),
                          )
                        : Text('$value', style: body(14.5, 600)),
                  ),
                ],
              ),
            for (final old in past)
              if (_answers[old['status']] case final answer?)
                Text(
                  'Demande $answer le ${_longDay(old['decided_at'])}'
                  '${old['reason'] == '' ? '' : ' : ${old['reason']}'}',
                  style: body(13.5, 600, AppColors.honey),
                ),
          ],
        ),
      ),
    );
  }
}
