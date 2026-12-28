import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'models.dart';
import 'repository.dart';

/// Tirer la page vers le bas. Sans réseau, on le dit et les chants restent là.
Future<void> refreshSongs(BuildContext context, WidgetRef ref) async {
  try {
    await ref.read(catalogueProvider.notifier).refresh();
  } on ApiException catch (error) {
    if (context.mounted) showMessage(context, error.message);
  }
}

class WorkRow extends StatelessWidget {
  const WorkRow(this.work, {super.key});

  final Work work;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(12),
    onTap: () => openPage(context, '/song/${work.id}'),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Cover(work.id, radius: 11),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  work.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: body(15.5, 600),
                ),
                Text(
                  work.byline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: body(13, 400, AppColors.textSoft),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 10,
                  children: [
                    if (work.audio.isNotEmpty) _mark('audio', 'Audio'),
                    if (work.score.isNotEmpty) _mark('sheet', 'Partition'),
                    if (work.hasLyrics) _mark('text', 'Paroles'),
                  ],
                ),
              ],
            ),
          ),
          const AppIcon('right', size: 16, color: AppColors.textSoft),
        ],
      ),
    ),
  );

  Widget _mark(String icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      AppIcon(icon, size: 14, color: AppColors.honey),
      Text(label, style: body(12.5, 500, AppColors.textSoft)),
    ],
  );
}

/// Résultats d'une recherche, à mettre dans une page qui défile.
class WorkResults extends ConsumerWidget {
  const WorkResults(
    this.query, {
    super.key,
    this.limit,
    this.countLabel,
    this.empty = 'Aucun chant pour le moment.',
  });

  final WorkQuery query;
  final int? limit;
  final String Function(int total)? countLabel;
  final String empty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(workListProvider(query));
    if (list.hasError && !list.isLoading) {
      return ErrorPanel(
        '${list.error}',
        onRetry: () => ref.invalidate(workListProvider(query)),
      );
    }
    final data = list.value;
    if (data == null) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final works = limit == null ? data.works : data.works.take(limit!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (countLabel != null && data.total > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Semantics(
              liveRegion: true,
              child: Text(
                countLabel!(data.total),
                style: body(14, 600, AppColors.textSoft),
              ),
            ),
          ),
        if (data.works.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(empty, style: body(15, 400, AppColors.textSoft)),
          ),
        for (final work in works) WorkRow(work),
        if (limit == null && data.more)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              'Chargement de la suite…',
              textAlign: TextAlign.center,
              style: body(14, 500, AppColors.textSoft),
            ),
          ),
      ],
    );
  }
}

/// Charge la suite de la liste quand on approche du bas de la page.
class LoadMoreOnScroll extends ConsumerWidget {
  const LoadMoreOnScroll(this.query, {super.key, required this.child});

  final WorkQuery query;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      NotificationListener<ScrollNotification>(
        onNotification: (scroll) {
          if (scroll.metrics.axis == Axis.vertical &&
              scroll.metrics.extentAfter < 600) {
            ref.read(workListProvider(query).notifier).loadMore();
          }
          return false;
        },
        child: child,
      );
}

/// Filtres sur une ligne qui défile jusqu'au bord de l'écran.
class ChoiceStrip extends StatelessWidget {
  const ChoiceStrip(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    clipBehavior: Clip.none,
    child: Row(spacing: 8, children: children),
  );
}
