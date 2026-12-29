import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

typedef Json = Map<String, dynamic>;
typedef Paged = ({List<Json> rows, int count, bool more});

/// `path` : l'adresse, et `pages` : combien de pages sont montrées.
final pagedProvider = FutureProvider.autoDispose
    .family<Paged, ({String path, int pages})>((ref, query) async {
      final api = ref.watch(apiProvider);
      final uri = Uri.parse(query.path);
      final rows = <Json>[];
      var count = 0;
      var more = true;
      for (var page = 1; more && page <= query.pages; page++) {
        final json = await api.get(uri.path, {
          ...uri.queryParameters,
          'page': '$page',
        }) as Json;
        rows.addAll((json['results'] as List).cast<Json>());
        count = json['count'] as int? ?? rows.length;
        more = json['next'] != null;
      }
      return (rows: rows, count: count, more: more);
    });

/// « 29/12/2026 à 14:05 »
String dayTime(String date) {
  final d = DateTime.parse(date).toLocal();
  String two(int n) => '$n'.padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)}:'
      '${two(d.minute)}';
}

/// « Audio Alto », « Partition » ou « Paroles ».
String contentName(Object? kind, Object? voice) => [
  switch (kind) {
    'AUDIO' => 'Audio',
    'SCORE' => 'Partition',
    _ => 'Paroles',
  },
  ?voice,
].join(' ');

/// Une liste d'administration : lecture, suite, erreur et rien à montrer.
class PagedPage extends ConsumerStatefulWidget {
  const PagedPage(
    this.name, {
    super.key,
    required this.path,
    required this.empty,
    required this.line,
    this.choices,
  });

  final String name;
  final String path;
  final String empty;
  final Widget Function(Json row) line;
  final Widget? choices;

  @override
  ConsumerState<PagedPage> createState() => _PagedPageState();
}

class _PagedPageState extends ConsumerState<PagedPage> {
  int _pages = 1;

  @override
  void didUpdateWidget(PagedPage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _pages = 1;
  }

  @override
  Widget build(BuildContext context) {
    final query = (path: widget.path, pages: _pages);
    final list = ref.watch(pagedProvider(query));
    final data = list.value;
    return AppPage(
      onRefresh: () async {
        ref.invalidate(pagedProvider);
        try {
          await ref.read(pagedProvider(query).future);
        } on ApiException {
          // La page montre déjà l'erreur.
        }
      },
      children: [
        BackHeader(widget.name, onBack: () => goBack(context, '/settings')),
        const SizedBox(height: 18),
        if (widget.choices case final choices?) ...[
          choices,
          const SizedBox(height: 18),
        ],
        if (list.hasError && !list.isLoading)
          ErrorPanel(
            '${list.error}',
            onRetry: () => ref.invalidate(pagedProvider(query)),
          )
        else if (data == null)
          const LoadingRows(picture: 40)
        else if (data.rows.isEmpty)
          Text(widget.empty, style: body(15, 400, AppColors.textSoft))
        else ...[
          for (final row in data.rows) widget.line(row),
          if (data.more)
            LinkButton('Voir la suite', () => setState(() => _pages++)),
        ],
      ],
    );
  }
}

/// Une ligne à toucher, qui ouvre une feuille en bas de l'écran.
class PagedLine extends StatelessWidget {
  const PagedLine(this.text, this.details, this.sheet, {super.key, this.icon});

  final String text;
  final List<String> details;
  final Widget sheet;
  final String? icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          backgroundColor: AppColors.surface,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => sheet,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              if (icon case final icon?) ...[
                AppIcon(icon, size: 21, color: AppColors.honey),
                const SizedBox(width: 13),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text, style: body(15.5, 600)),
                    for (final line in details)
                      Text(line, style: body(13, 400, AppColors.textSoft)),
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

/// Le cadre commun de ces feuilles.
class SheetFrame extends StatelessWidget {
  const SheetFrame({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .88,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          0,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    ),
  );
}
