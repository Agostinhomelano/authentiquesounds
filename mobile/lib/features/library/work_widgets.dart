import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../downloads/download_widgets.dart';
import '../player/now_playing.dart';
import '../player/player.dart';
import '../player/queue.dart';
import 'covers.dart';
import 'models.dart';
import 'news.dart';
import 'repository.dart';

/// Tirer la page vers le bas. Sans réseau, on le dit et les chants restent là.
Future<void> refreshSongs(BuildContext context, WidgetRef ref) async {
  try {
    await ref.read(catalogueProvider.notifier).refresh();
  } on ApiException catch (error) {
    if (context.mounted) showMessage(context, error.message);
  }
}

class WorkRow extends ConsumerWidget {
  const WorkRow(
    this.work, {
    super.key,
    this.among = const [],
    this.onTap,
    this.trailing,
    this.arriving = false,
    this.note,
  });

  /// Pourquoi ce chant est proposé, à la place de l'auteur.
  final String? note;

  final Work work;

  /// La liste affichée : le lecteur enchaîne dans cet ordre.
  final Iterable<Work> among;

  /// Sans rien, le chant s'ouvre.
  final VoidCallback? onTap;
  final Widget? trailing;

  /// La liste vient de s'ouvrir : elle se place sur le chant en cours.
  final bool arriving;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept = watchKept(ref, work.files);
    final fresh = ref.watch(
      newsProvider.select((news) => news.songs.contains(work.id)),
    );
    final playing = ref.watch(nowPlayingProvider(work.id));
    final row = InkWell(
      borderRadius: BorderRadius.circular(12),
      onLongPress: onTap == null
          ? () => openSongOptions(context, ref, work)
          : null,
      onTap:
          onTap ??
          () {
            ref.read(playerProvider.notifier).offer([
              for (final song in among)
                if (song.audio.isNotEmpty) song.id,
            ]);
            openPage(context, '/song/${work.id}');
          },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            KeptBadge(
              kept,
              child: PlayingCover(
                work.id,
                radius: 11,
                child: SongCover(work, radius: 11),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    work.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: body(
                      15.5,
                      600,
                      playing == null ? AppColors.text : AppColors.amber,
                    ),
                  ),
                  Text(
                    note ?? work.byline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: body(13, 400, AppColors.textSoft),
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 10,
                    children: [
                      if (fresh) const NewMark(),
                      if (playing != null) PlayingLabel(playing),
                      if (kept != Kept.none) KeptLabel(kept),
                      if (work.audio.isNotEmpty) _mark('audio', 'Audio'),
                      if (work.score.isNotEmpty) _mark('sheet', 'Partition'),
                      if (work.hasLyrics) _mark('text', 'Paroles'),
                    ],
                  ),
                ],
              ),
            ),
            trailing ??
                RoundButton(
                  'dots',
                  'Options pour ${work.title}',
                  () => openSongOptions(context, ref, work),
                  color: AppColors.textSoft,
                  iconSize: 20,
                ),
          ],
        ),
      ),
    );
    // Une liste où l'on coche des chants reste où elle est.
    return among.isEmpty
        ? row
        : FollowPlaying(work.id, arriving: arriving, child: row);
  }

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
    this.rowOf,
  });

  final WorkQuery query;
  final int? limit;
  final String Function(int total)? countLabel;
  final String empty;
  final Widget Function(Work work)? rowOf;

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
      return const LoadingRows();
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
        Columns([
          for (final work in works)
            rowOf?.call(work) ?? WorkRow(work, among: works),
        ]),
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

/// Champ de recherche. Attend une petite pause dans la frappe avant de chercher.
class SearchField extends StatefulWidget {
  const SearchField(
    this.onSearch, {
    super.key,
    this.hint = 'Titre, auteur, paroles…',
  });

  final String hint;

  final ValueChanged<String> onSearch;

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  final _input = TextEditingController();
  Timer? _pause;

  @override
  void dispose() {
    _pause?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _typed(String value) {
    _pause?.cancel();
    _pause = Timer(
      const Duration(milliseconds: 350),
      () => widget.onSearch(value.trim()),
    );
  }

  void _clear() {
    _pause?.cancel();
    _input.clear();
    widget.onSearch('');
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(left: 14),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: AppColors.amber, width: 1.5),
    ),
    child: Row(
      children: [
        const AppIcon('search', size: 20, color: AppColors.amber),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            label: 'Rechercher un chant',
            child: TextField(
              controller: _input,
              onChanged: _typed,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              style: body(16.5),
              decoration: InputDecoration(
                border: InputBorder.none,
                hintText: widget.hint,
                hintStyle: body(16.5, 400, AppColors.textSoft),
              ),
            ),
          ),
        ),
        RoundButton(
          'x',
          'Effacer',
          _clear,
          color: AppColors.textSoft,
          iconSize: 18,
        ),
      ],
    ),
  );
}

/// Filtres sur une ligne qui défile jusqu'au bord de l'écran.
class ChoiceStrip extends StatelessWidget {
  const ChoiceStrip(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => WideScreen.of(context)
      // La souris ne fait pas glisser une ligne : tout reste visible.
      ? Wrap(spacing: 8, runSpacing: 8, children: children)
      : SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(spacing: 8, children: children),
        );
}
