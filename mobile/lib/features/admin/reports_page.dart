import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/session.dart';
import '../library/manage.dart';
import '../library/models.dart';
import '../library/repository.dart';
import '../lists/list_sheets.dart';
import 'paged.dart';

/// Un membre signale un problème dans un chant. Il faut un compte.
void reportProblem(BuildContext context, WidgetRef ref, Version version) {
  if (ref.read(sessionProvider).member == null) {
    showMessage(context, 'Connecte-toi pour signaler un problème.');
    openPage(context, '/login');
    return;
  }
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ReportSheet(version),
  );
}

class _ReportSheet extends ConsumerStatefulWidget {
  const _ReportSheet(this.version);

  final Version version;

  @override
  ConsumerState<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends ConsumerState<_ReportSheet> with FormSending {
  final _details = TextEditingController();
  late Resource? _resource = widget.version.resources.length == 1
      ? widget.version.resources.single
      : null;
  String? _problem;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  static List<String> _problems(Resource? resource) => [
    ...switch (resource?.kind) {
      'AUDIO' => const ['Mauvais son', 'Mauvaise voix'],
      'SCORE' => const ['Page illisible', 'Page manquante'],
      'LYRICS' => const ['Erreur dans les paroles'],
      _ => const <String>[],
    },
    'Ce n’est pas ce chant',
    'Partagé sans autorisation',
    'Autre',
  ];

  void _send() => submit(() async {
    await ref.read(apiProvider).post('resources/${_resource!.id}/report/', {
      'reason': [
        _problem!,
        _details.text.trim(),
      ].where((part) => part.isNotEmpty).join(' : '),
    });
    if (!mounted) return;
    showMessage(context, 'Merci. Ton signalement est envoyé.');
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) {
    final resources = widget.version.resources;
    return SheetFrame(
      children: [
        Text('Signaler un problème', style: title(22)),
        const SizedBox(height: 14),
        if (resources.length > 1) ...[
          Text('Où ?', style: body(13, 600, AppColors.textSoft)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final resource in resources)
                ChoiceButton(
                  contentName(
                    resource.kind,
                    resource.kind == 'LYRICS' ? null : resource.part.name,
                  ),
                  resource == _resource,
                  () => setState(() {
                    if (resource.kind != _resource?.kind) _problem = null;
                    _resource = resource;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (_resource != null) ...[
          Text('Quel problème ?', style: body(13, 600, AppColors.textSoft)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final problem in _problems(_resource))
                ChoiceButton(
                  problem,
                  problem == _problem,
                  () => setState(() => _problem = problem),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (_problem != null) ...[
          AppField(
            _problem == 'Autre' ? 'Explique' : 'Précision (facultative)',
            _details,
            capitalization: TextCapitalization.sentences,
            lines: 2,
            error: fieldError('reason'),
          ),
          const SizedBox(height: 16),
        ],
        if (error != null && fieldError('reason') == null) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 14),
        ],
        ListenableBuilder(
          listenable: _details,
          builder: (_, _) => AppButton(
            'Valider',
            busy: busy,
            onPressed:
                _resource == null ||
                    _problem == null ||
                    _problem == 'Autre' && _details.text.trim().isEmpty
                ? null
                : _send,
          ),
        ),
      ],
    );
  }
}

/// Les signalements à traiter.
class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context) => PagedPage(
    'Signalements',
    path: 'reports/',
    empty: 'Aucun signalement à traiter.',
    line: (row) => PagedLine(
      row['title'] as String,
      [contentName(row['kind'], row['voice_label']), '« ${row['reason']} »'],
      _HandleSheet(row),
      icon: 'flag',
      key: ValueKey(row['id']),
    ),
  );
}

class _HandleSheet extends ConsumerStatefulWidget {
  const _HandleSheet(this.row);

  final Json row;

  @override
  ConsumerState<_HandleSheet> createState() => _HandleSheetState();
}

class _HandleSheetState extends ConsumerState<_HandleSheet> with FormSending {
  /// Vrai : retirer le contenu. Rien ne part avant « Valider ».
  bool? _remove;

  void _save() => submit(() async {
    final api = ref.read(apiProvider);
    final catalogue = ref.read(catalogueProvider.notifier);
    final row = widget.row;
    final remove = _remove!;
    if (remove) {
      await api.delete('resources/${row['resource']}/');
    } else {
      await api.post('reports/${row['id']}/resolve/', const {});
    }
    ref.invalidate(pagedProvider);
    if (remove) await reloadSongs(catalogue);
    if (!mounted) return;
    showMessage(
      context,
      remove ? 'Contenu mis à la corbeille.' : 'Signalement classé.',
    );
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    return SheetFrame(
      children: [
        Text(row['title'] as String, style: title(22)),
        const SizedBox(height: 6),
        Text(
          contentName(row['kind'], row['voice_label']),
          style: body(15, 600, AppColors.honey),
        ),
        const SizedBox(height: 12),
        Text('« ${row['reason']} »', style: body(16, 500)),
        const SizedBox(height: 6),
        Text(
          '${row['reporter']} · ${dayTime(row['created_at'] as String)}',
          style: body(13.5, 400, AppColors.textSoft),
        ),
        const SizedBox(height: 16),
        AppButton(
          'Ouvrir le chant',
          secondary: true,
          onPressed: () => openPage(context, '/song/${row['work']}'),
        ),
        const SizedBox(height: 12),
        ChoiceRow(
          'C’est réglé',
          'Le contenu reste dans la bibliothèque',
          _remove == false,
          () => setState(() => _remove = false),
        ),
        ChoiceRow(
          'Retirer ce contenu',
          'Il va dans la corbeille',
          _remove == true,
          () => setState(() => _remove = true),
        ),
        const SizedBox(height: 14),
        if (error != null) ...[
          ErrorPanel(error!.message),
          const SizedBox(height: 14),
        ],
        AppButton(
          'Valider',
          busy: busy,
          onPressed: _remove == null ? null : _save,
        ),
      ],
    );
  }
}
