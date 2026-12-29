import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/session.dart';
import '../library/work_widgets.dart';
import 'leader_requests.dart';
import 'portrait.dart';

const _levels = {
  'COMMUNITY': ' (communauté)',
  'FLOCK': ' (bergerie)',
  'DISTRICT': ' (district)',
};

typedef _Query = ({String search, String? role, int pages});

final _membersProvider = FutureProvider.autoDispose
    .family<({List<Member> rows, bool more}), _Query>((ref, query) async {
      final api = ref.watch(apiProvider);
      final rows = <Member>[];
      var more = true;
      for (var page = 1; more && page <= query.pages; page++) {
        final json = await api.get('users/', {
          'page': '$page',
          if (query.search.isNotEmpty) 'search': query.search,
          'role': ?query.role,
        }) as Json;
        rows.addAll((json['results'] as List).cast<Json>().map(Member.new));
        more = json['next'] != null;
      }
      return (rows: rows, more: more);
    });

final _memberProvider = FutureProvider.autoDispose.family<Member, String>(
  (ref, id) async =>
      Member(await ref.watch(apiProvider).get('users/$id/') as Json),
);

class MembersPage extends ConsumerStatefulWidget {
  const MembersPage({super.key});

  @override
  ConsumerState<MembersPage> createState() => _MembersPageState();
}

class _MembersPageState extends ConsumerState<MembersPage> {
  _Query _query = (search: '', role: null, pages: 1);

  /// Gardés pendant une recherche, pour que la page ne clignote pas.
  ({List<Member> rows, bool more})? _last;

  void _ask({String? search, String? role, int pages = 1}) => setState(
    () => _query = (search: search ?? _query.search, role: role, pages: pages),
  );

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(_membersProvider(_query));
    if (list.hasValue) _last = list.value;
    final data = _last;
    return AppPage(
      onRefresh: () async {
        try {
          ref.invalidate(_membersProvider(_query));
          await ref.read(_membersProvider(_query).future);
        } on ApiException {
          // La page montre déjà l'erreur.
        }
      },
      children: [
        BackHeader('Membres', onBack: () => goBack(context, '/settings')),
        const SizedBox(height: 16),
        SearchField(
          (text) => _ask(search: text, role: _query.role),
          hint: 'Nom, e-mail ou communauté',
        ),
        const SizedBox(height: 14),
        ChoiceStrip([
          for (final (code, label) in const [
            (null, 'Tous'),
            ('CHORISTE', 'Choristes'),
            ('DIRIGEANT', 'Dirigeants'),
            ('SOUS_ADMIN', 'Sous-administrateurs'),
            ('ADMIN', 'Administrateurs'),
          ])
            ChoiceButton(label, _query.role == code, () => _ask(role: code)),
        ]),
        const SizedBox(height: 16),
        if (list.hasError && !list.isLoading)
          ErrorPanel(
            '${list.error}',
            onRetry: () => ref.invalidate(_membersProvider(_query)),
          )
        else if (data == null)
          const LoadingRows()
        else if (data.rows.isEmpty)
          Text('Aucun membre trouvé.', style: body(15, 400, AppColors.textSoft))
        else ...[
          for (final member in data.rows)
            PersonLine(
              member.fullName,
              member.photo,
              [
                member.roleAndPlace,
                if (member.leads == null) ?member.community?['name'] as String?,
              ].join(' · '),
              () => openPage(context, '/members/${member.id}'),
              key: ValueKey(member.id),
            ),
          if (data.more)
            LinkButton(
              'Voir la suite',
              () => _ask(role: _query.role, pages: _query.pages + 1),
            ),
        ],
      ],
    );
  }
}

/// Un membre : qui il est, et le rôle qu'on lui donne.
class MemberPage extends ConsumerStatefulWidget {
  const MemberPage(this.id, {super.key});

  final String id;

  @override
  ConsumerState<MemberPage> createState() => _MemberPageState();
}

class _MemberPageState extends ConsumerState<MemberPage> with FormSending {
  final _reason = TextEditingController();
  String? _role;
  String? _level;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _save(Member member, String role, String level) {
    if (_reason.text.trim().length < 3) {
      refuse({'reason': 'Écris le motif.'});
      return;
    }
    submit(() async {
      await ref.read(apiProvider).post('users/${member.id}/role/', {
        'role': role,
        if (role == 'DIRIGEANT') 'level': level,
        'reason': _reason.text.trim(),
      });
      ref
        ..invalidate(_memberProvider(member.id))
        ..invalidate(_membersProvider)
        ..invalidate(leaderRequestsProvider);
      if (!mounted) return;
      setState(() {
        _role = _level = null;
        _reason.clear();
      });
      showMessage(context, 'Rôle mis à jour.');
      if (member.id == ref.read(sessionProvider).member?.id) {
        await ref.read(sessionProvider.notifier).refreshMember();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final answer = ref.watch(_memberProvider(widget.id));
    final member = answer.value;
    return AppPage(
      children: [
        BackHeader('Membre', onBack: () => goBack(context, '/members')),
        const SizedBox(height: 18),
        if (answer.hasError && !answer.isLoading)
          ErrorPanel(
            '${answer.error}',
            onRetry: () => ref.invalidate(_memberProvider(widget.id)),
          )
        else if (member == null)
          const LoadingRows()
        else
          ..._content(member),
      ],
    );
  }

  List<Widget> _content(Member member) {
    final place = member.community;
    final main = ref.watch(sessionProvider).member?.isMain ?? false;
    final history = (member.json['role_changes'] as List? ?? const [])
        .cast<Json>();
    return [
      Row(
        children: [
          Portrait(member.fullName, member.photo, size: 84),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Text(member.fullName, style: title(23)),
                Pill(member.roleAndPlace),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 18),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            for (final (label, value) in [
              ('E-mail', member.email),
              if (member.phone.isNotEmpty) ('Téléphone', member.phone),
              if (member.ministry != null) ('Ministère', member.ministry!),
              if (place != null) ...[
                ('Communauté', place['name'] as String),
                if (place['flock'] != null)
                  ('Bergerie', place['flock'] as String),
                ('District', place['district'] as String),
              ],
            ])
              Text('$label : $value', style: body(14.5)),
          ],
        ),
      ),
      const SizedBox(height: 18),
      // Confort seulement : Django refuse de toute façon.
      if (member.isAdministrator && !main)
        const InfoPanel(
          'Seul l’administrateur principal change le rôle d’un administrateur.',
        )
      else
        _roleForm(member, main),
      if (history.isNotEmpty) ...[
        const SizedBox(height: 22),
        Text('Changements de rôle', style: body(16, 700)),
        const SizedBox(height: 8),
        for (final change in history)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '${shortDay(change['created_at'] as String)} · '
              '${roleName(change['old_role'])} → '
              '${roleName(change['new_role'])}'
              '${_levels[change['level']] ?? ''}\n'
              '${change['reason']}'
              '${change['changed_by'] == null ? '' : ' (${change['changed_by']})'}',
              style: body(13.5, 400, AppColors.textSoft),
            ),
          ),
      ],
    ];
  }

  Widget _roleForm(Member member, bool main) {
    final role = _role ?? member.roleCode;
    final level = _level ?? (member.level.isEmpty ? 'COMMUNITY' : member.level);
    final leads = role == 'DIRIGEANT';
    final changed = role != member.roleCode || leads && level != member.level;
    final place = member.community;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Rôle', style: body(16, 700, AppColors.amber)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final code in [
                'CHORISTE',
                'DIRIGEANT',
                if (main) ...['SOUS_ADMIN', 'ADMIN'],
              ])
                ChoiceButton(
                  roleName(code),
                  role == code,
                  () => setState(() => _role = code),
                ),
            ],
          ),
          if (leads) ...[
            const SizedBox(height: 16),
            Text('Dirige', style: body(13, 600, AppColors.textSoft)),
            const SizedBox(height: 8),
            if (place == null)
              Text(
                'Ce membre n’a pas encore choisi sa communauté.',
                style: body(14, 400, AppColors.textSoft),
              )
            else
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final (code, label) in [
                    ('COMMUNITY', 'Communauté ${place['name']}'),
                    if (place['flock'] != null)
                      ('FLOCK', 'Bergerie ${place['flock']}'),
                    ('DISTRICT', 'District ${place['district']}'),
                  ])
                    ChoiceButton(
                      label,
                      level == code,
                      () => setState(() => _level = code),
                    ),
                ],
              ),
          ],
          if (changed) ...[
            const SizedBox(height: 16),
            AppField(
              'Motif',
              _reason,
              placeholder: 'Nommé par le comité',
              capitalization: TextCapitalization.sentences,
              error: fieldError('reason'),
            ),
          ],
          if (error != null && fieldError('reason') == null) ...[
            const SizedBox(height: 14),
            ErrorPanel(
              fieldError('role') ?? fieldError('level') ?? error!.message,
            ),
          ],
          const SizedBox(height: 16),
          AppButton(
            'Valider',
            busy: busy,
            onPressed: changed ? () => _save(member, role, level) : null,
          ),
        ],
      ),
    );
  }
}

/// « 29/12/2026 »
String shortDay(String date) {
  final d = DateTime.parse(date).toLocal();
  String two(int n) => '$n'.padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year}';
}
