import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/device.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/session.dart';
import '../library/covers.dart';
import '../library/home_page.dart';
import '../library/models.dart';
import '../library/news.dart';
import '../library/repository.dart';
import '../library/work_widgets.dart';
import '../player/mini_player.dart';
import '../player/now_playing.dart';
import '../profile/more_menu.dart';
import 'heart.dart';
import 'list_sheets.dart';
import 'lists.dart';
import 'reminders.dart';

/// Relit les listes et les chants : un événement peut avoir un chant tout neuf.
Future<void> refreshLists(BuildContext context, WidgetRef ref) => tryChange(
  context,
  () => Future.wait([
    ref.read(listsProvider.notifier).refresh(),
    ref.read(catalogueProvider.notifier).refresh(),
  ]),
);

/// L'onglet montre les événements plutôt que les playlists.
class EventsShown extends Notifier<bool> {
  @override
  bool build() => false;

  void show(bool events) => state = events;
}

final eventsShownProvider = NotifierProvider<EventsShown, bool>(
  EventsShown.new,
);

class ListsPage extends ConsumerWidget {
  const ListsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final events = ref.watch(eventsShownProvider);
    void show(bool events) =>
        ref.read(eventsShownProvider.notifier).show(events);
    final member = ref.watch(sessionProvider).member;
    return AppPage(
      broad: true,
      onRefresh: member == null ? null : () => refreshLists(context, ref),
      children: [
        const SizedBox(height: 20),
        const TabHeader('Playlists'),
        const SizedBox(height: 18),
        ChoiceStrip([
          ChoiceButton('Mes playlists', !events, () => show(false)),
          ChoiceButton(
            'Événements',
            events,
            () => show(true),
            count: ref.watch(
              newsProvider.select((news) => news.unseenEvents.length),
            ),
          ),
        ]),
        const SizedBox(height: 18),
        ListsView(events: events),
      ],
    );
  }
}

/// Les playlists du membre, ou les événements, avec de quoi en créer.
class ListsView extends ConsumerStatefulWidget {
  const ListsView({super.key, required this.events});

  final bool events;

  @override
  ConsumerState<ListsView> createState() => _ListsViewState();
}

class _ListsViewState extends ConsumerState<ListsView> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) ref.read(listsProvider.notifier).refreshQuietly();
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: ref.watch(sessionProvider).member == null
        ? [
            const InfoPanel(
              'Connecte-toi pour créer des playlists et suivre les événements.',
            ),
            const SizedBox(height: 18),
            Snug(
              AppButton(
                'Se connecter',
                onPressed: () => openPage(context, '/login'),
              ),
            ),
          ]
        : [
            Snug(
              AppButton(
                widget.events ? 'Nouvel événement' : 'Nouvelle playlist',
                icon: 'plus',
                secondary: true,
                onPressed: () => createList(context, event: widget.events),
              ),
            ),
            const SizedBox(height: 14),
            ..._content(),
          ],
  );

  List<Widget> _content() {
    final all = ref.watch(listsProvider);
    if (all.value == null) {
      return [
        if (all.hasError && !all.isLoading)
          ErrorPanel(
            '${all.error}',
            onRetry: () => ref.invalidate(listsProvider),
          )
        else
          const LoadingRows(),
      ];
    }
    final lists = all.value!.where(
      (list) => list.isActivity == widget.events && !list.isFavorites,
    );
    final favorites = widget.events ? null : _FavoritesLine(_favorites(all));
    if (lists.isEmpty) {
      return [
        ?favorites,
        if (favorites != null) const SizedBox(height: 8),
        Text(
          widget.events
              ? 'Aucun événement. Prépare ici les chants d’un concert ou d’une répétition.'
              : 'Aucune playlist. Rassemble ici les chants que tu écoutes ou prépares.',
          style: body(15, 400, AppColors.textSoft),
        ),
      ];
    }
    return [
      Columns([
        ?favorites,
        for (final list
            in widget.events ? byDate(lists, DateTime.now()) : lists.toList())
          _ListLine(list, key: ValueKey(list.id)),
      ]),
    ];
  }
}

SongList? _favorites(AsyncValue<List<SongList>> all) =>
    all.value?.where((list) => list.isFavorites).firstOrNull;

void _openFavorites(BuildContext context) =>
    openPage(context, '/lists/${SongList.favorites}');

/// Toujours là, même vide : on sait où les favoris se rangent.
class _FavoritesLine extends StatelessWidget {
  const _FavoritesLine(this.list);

  final SongList? list;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(13),
    onTap: () => _openFavorites(context),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Container(
            width: 60,
            height: 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surfaceHigh,
              borderRadius: BorderRadius.circular(13),
            ),
            child: const AppIcon('heartf', color: AppColors.amber),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Favoris', style: body(15.5, 600)),
                Text(
                  countSongs(list?.works.length ?? 0),
                  style: body(13, 400, AppColors.textSoft),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Crée une liste, puis l'ouvre pour y ajouter des chants.
Future<void> createList(BuildContext context, {bool event = false}) async {
  final made = await openListForm(context, activity: event);
  if (made != null && context.mounted) openPage(context, '/lists/${made.id}');
}

/// Sur l'accueil : les playlists, puis les événements à venir.
class HomeLists extends ConsumerWidget {
  const HomeLists({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(sessionProvider).member == null) {
      return const SizedBox.shrink();
    }
    final all = ref.watch(listsProvider).value;
    if (all == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final lists = [
      ...all.where((list) => !list.isActivity && !list.isFavorites),
      ...byDate(
        all.where(
          (list) => list.isActivity && !(list.date?.isBefore(today) ?? false),
        ),
        now,
      ),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Mes playlists', style: body(18, 700))),
              LinkButton('Tout voir', () => context.go('/lists')),
            ],
          ),
          const SizedBox(height: 6),
          _shelf(WideScreen.of(context), [
            _Card(
              'Favoris',
              countSongs(
                all
                        .where((list) => list.isFavorites)
                        .firstOrNull
                        ?.works
                        .length ??
                    0,
              ),
              const AppIcon('heartf', size: 34, color: AppColors.amber),
              () => _openFavorites(context),
            ),
            for (final list in lists.take(10)) _ListCard(list),
            _Card(
              'Nouvelle playlist',
              '',
              const AppIcon('plus', size: 30, color: AppColors.amber),
              () => createList(context),
            ),
          ]),
        ],
      ),
    );
  }
}

/// À la souris, rien à faire glisser : les listes passent à la ligne.
Widget _shelf(bool wide, List<Widget> cards) => wide
    ? Wrap(spacing: 18, runSpacing: 14, children: cards)
    : SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 13,
          children: cards,
        ),
      );

class _ListCard extends ConsumerWidget {
  const _ListCard(this.list);

  final SongList list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(listSongsProvider(list.works.join(','))).value;
    return _Card(
      list.title,
      list.day ?? countSongs(songs?.length ?? list.works.length),
      songs != null && songs.isNotEmpty
          ? SongCover(songs.first, size: _Card.side, radius: 14)
          : const AppIcon('list', size: 30, color: AppColors.honey),
      () => openPage(context, '/lists/${list.id}'),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card(this.name, this.detail, this.picture, this.onTap);

  static const side = 116.0;

  final String name;
  final String detail;
  final Widget picture;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(14),
    child: SizedBox(
      width: side,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: side,
            height: side,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.surfaceHigh,
              borderRadius: BorderRadius.circular(14),
            ),
            child: picture,
          ),
          const SizedBox(height: 7),
          Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: body(14, 600),
          ),
          if (detail.isNotEmpty)
            Text(detail, style: body(12.5, 400, AppColors.textSoft)),
        ],
      ),
    ),
  );
}

class _ListLine extends ConsumerWidget {
  const _ListLine(this.list, {super.key});

  final SongList list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(listSongsProvider(list.works.join(','))).value;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(13),
            onTap: () => openPage(context, '/lists/${list.id}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  if (songs != null && songs.isNotEmpty)
                    SongCover(songs.first, size: 60, radius: 13)
                  else
                    Container(
                      width: 60,
                      height: 60,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceHigh,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: const AppIcon('list', color: AppColors.honey),
                    ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          list.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: body(15.5, 600),
                        ),
                        Text(
                          [
                            countSongs(songs?.length ?? list.works.length),
                            ?list.day,
                            if (!list.mine) 'par ${list.owner}',
                          ].join(' · '),
                          style: body(13, 400, AppColors.textSoft),
                        ),
                        if (ref.watch(
                          newsProvider.select(
                            (news) => news.events.contains(list.id),
                          ),
                        ))
                          const NewMark(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (list.mine)
          RoundButton(
            'dots',
            'Options pour ${list.title}',
            () => openListForm(context, list: list),
            color: AppColors.textSoft,
          ),
      ],
    );
  }
}

/// Un événement à venir, sur un téléphone.
class _Bell extends ConsumerStatefulWidget {
  const _Bell(this.event);

  final String event;

  @override
  ConsumerState<_Bell> createState() => _BellState();
}

class _BellState extends ConsumerState<_Bell> {
  @override
  void initState() {
    super.initState();
    // C'est le moment où un rappel a du sens pour le membre.
    Future.microtask(() {
      if (mounted) ref.read(remindersProvider.notifier).ask();
    });
  }

  @override
  Widget build(BuildContext context) {
    final muted = ref.watch(
      remindersProvider.select((r) => r.muted.contains(widget.event)),
    );
    return RoundButton(
      muted ? 'bellx' : 'bell',
      muted ? 'Activer le rappel' : 'Couper le rappel',
      () {
        ref.read(remindersProvider.notifier).mute(widget.event, !muted);
        showMessage(context, muted ? 'Rappel activé.' : 'Rappel coupé.');
      },
      color: muted ? AppColors.textSoft : AppColors.honey,
    );
  }
}

class ListPage extends ConsumerStatefulWidget {
  const ListPage(this.id, {super.key});

  final String id;

  @override
  ConsumerState<ListPage> createState() => _ListPageState();
}

class _ListPageState extends ConsumerState<ListPage> {
  bool _editing = false;

  /// Faux dès qu'on range la liste : elle ne bouge plus toute seule.
  bool _arriving = true;

  /// Gardés pendant une relecture, pour que la page ne clignote pas.
  List<Work>? _songs;

  void _move(SongList list, List<Work> songs, int from, int to) {
    final ids = [for (final song in songs) song.id];
    ids.insert(to, ids.removeAt(from));
    // Un chant retiré de la bibliothèque reviendra peut-être : on le garde.
    final hidden = list.works.where((id) => !ids.contains(id)).toList();
    tryChange(
      context,
      () => ref.read(listsProvider.notifier).reorder(list, [...ids, ...hidden]),
    );
  }

  bool _reminds(SongList list) {
    final date = list.date;
    return list.isActivity &&
        date != null &&
        DateUtils.dateOnly(DateTime.now()).compareTo(date) <= 0 &&
        ref.watch(deviceProvider).canStore;
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(listsProvider);
    final favorites = widget.id == SongList.favorites;
    final list = favorites
        ? _favorites(all)
        : all.value?.where((list) => list.id == widget.id).firstOrNull;
    return AppPage(
      broad: true,
      bottom: MiniPlayer.under(context, ref),
      onRefresh: () => refreshLists(context, ref),
      children: [
        Row(
          children: [
            Expanded(
              child: BackHeader(
                list?.title ?? (favorites ? 'Favoris' : 'Liste'),
                subtitle: list == null || favorites
                    ? null
                    : [
                        list.isActivity ? 'Événement' : 'Playlist',
                        ?list.day,
                        if (!list.mine)
                          'par ${list.owner}'
                        else if (list.shared)
                          'partagé avec tous',
                      ].join(' · '),
                onBack: () => goBack(context, '/lists'),
              ),
            ),
            if (list != null && _reminds(list)) _Bell(list.id),
            if (list != null && list.mine && !favorites)
              RoundButton(
                'dots',
                'Options pour ${list.title}',
                () => openListForm(context, list: list),
              ),
          ],
        ),
        const SizedBox(height: 18),
        if (list != null)
          ..._content(list)
        else if (all.hasError && !all.isLoading)
          ErrorPanel(
            '${all.error}',
            onRetry: () => ref.invalidate(listsProvider),
          )
        else if (all.isLoading)
          const LoadingRows()
        else if (favorites)
          _noFavorite
        else
          const InfoPanel('Cette liste n’est plus disponible.'),
      ],
    );
  }

  static final _noFavorite = Text(
    'Touche le cœur d’un chant pour le retrouver ici.',
    style: body(15, 400, AppColors.textSoft),
  );

  List<Widget> _content(SongList list) {
    final read = ref.watch(listSongsProvider(list.works.join(',')));
    final byId = {
      for (final song in read.value ?? _songs ?? const <Work>[]) song.id: song,
    };
    final songs = [for (final id in list.works) ?byId[id]];
    if (read.hasValue) _songs = read.value;
    return [
      if (list.mine && !list.isFavorites) ...[
        Snug(
          AppButton(
            'Ajouter des chants',
            icon: 'plus',
            secondary: true,
            onPressed: () => openPage(context, '/lists/${list.id}/add'),
          ),
        ),
        const SizedBox(height: 14),
      ],
      Row(
        children: [
          Expanded(
            child: Text(
              countSongs(songs.length),
              style: body(14, 600, AppColors.textSoft),
            ),
          ),
          if (list.mine && !list.isFavorites && songs.isNotEmpty)
            LinkButton(
              _editing ? 'Terminé' : 'Ranger',
              () => setState(() {
                _editing = !_editing;
                _arriving = false;
              }),
            ),
        ],
      ),
      if (songs.isEmpty && list.isFavorites)
        _noFavorite
      else if (songs.isEmpty)
        Text(
          list.mine
              ? 'Ajoute tes premiers chants.'
              : 'Aucun chant pour le moment.',
          style: body(15, 400, AppColors.textSoft),
        )
      else if (_editing && list.mine) ...[
        Text(
          'Fais glisser pour changer l’ordre.',
          style: body(13.5, 400, AppColors.textSoft),
        ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: songs.length,
          onReorderItem: (from, to) => _move(list, songs, from, to),
          itemBuilder: (_, index) => EditLine(
            songs[index],
            index,
            () => tryChange(
              context,
              () => ref
                  .read(listsProvider.notifier)
                  .put(list, songs[index].id, present: false),
            ),
            key: ValueKey(songs[index].id),
          ),
        ),
      ] else
        Columns([
          for (final song in songs)
            WorkRow(
              song,
              among: songs,
              arriving: _arriving,
              trailing: list.isFavorites ? HeartButton(song.id) : null,
              key: ValueKey(song.id),
            ),
        ]),
    ];
  }
}

/// Un chant qu'on fait glisser ou qu'on retire.
class EditLine extends StatelessWidget {
  const EditLine(this.song, this.index, this.onRemove, {super.key, this.onTap});

  final Work song;
  final int index;
  final VoidCallback onRemove;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: Semantics(
              label: 'Déplacer ${song.title}',
              child: const SizedBox.square(
                dimension: 44,
                child: Center(
                  child: AppIcon('grip', color: AppColors.textSoft),
                ),
              ),
            ),
          ),
          PlayingCover(
            song.id,
            radius: 10,
            child: SongCover(song, size: 44, radius: 10),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  song.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: body(15, 600),
                ),
              ),
            ),
          ),
          RoundButton(
            'trash',
            'Retirer ${song.title}',
            onRemove,
            color: AppColors.error,
            iconSize: 20,
          ),
        ],
      ),
    ),
  );
}

/// Chercher des chants et les cocher, l'un après l'autre.
class AddSongsPage extends ConsumerStatefulWidget {
  const AddSongsPage(this.id, {super.key});

  final String id;

  @override
  ConsumerState<AddSongsPage> createState() => _AddSongsPageState();
}

class _AddSongsPageState extends ConsumerState<AddSongsPage> with FormSending {
  static const _most = 200;

  String _search = '';

  /// Chants cochés, dans l'ordre, et décochés. Rien n'est envoyé avant
  /// « Valider ».
  final _added = <String>[];
  final _removed = <String>{};

  void _toggle(SongList list, String work) => setState(() {
    if (list.works.contains(work)) {
      if (!_removed.remove(work)) _removed.add(work);
    } else if (!_added.remove(work)) {
      _added.add(work);
    }
  });

  void _save(SongList list) {
    final works = [
      for (final id in list.works)
        if (!_removed.contains(id)) id,
      for (final id in _added)
        if (!list.works.contains(id)) id,
    ];
    if (works.length > _most) {
      showMessage(context, 'Une liste contient $_most chants au maximum.');
      return;
    }
    submit(() async {
      await ref.read(listsProvider.notifier).reorder(list, works);
      if (mounted) goBack(context, '/lists/${widget.id}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = ref
        .watch(listsProvider)
        .value
        ?.where((list) => list.id == widget.id && list.mine)
        .firstOrNull;
    final query = (
      search: _search,
      kind: null,
      voice: null,
      category: null,
      recent: false,
    );
    final count = _added.length + _removed.length;
    return LoadMoreOnScroll(
      query,
      child: AppPage(
        bottom: list == null
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) ...[
                    ErrorPanel(error!.message),
                    const SizedBox(height: 10),
                  ],
                  AppButton(
                    count == 0 ? 'Valider' : 'Valider ($count)',
                    busy: busy,
                    onPressed: count == 0 ? null : () => _save(list),
                  ),
                ],
              ),
        children: [
          BackHeader(
            'Ajouter des chants',
            subtitle: list?.title,
            onBack: () => goBack(context, '/lists/${widget.id}'),
          ),
          const SizedBox(height: 18),
          if (list == null)
            const InfoPanel('Cette liste n’est plus disponible.')
          else ...[
            SearchField((search) => setState(() => _search = search)),
            const SizedBox(height: 14),
            WorkResults(
              query,
              empty: 'Aucun chant trouvé.',
              rowOf: (work) => _line(list, work),
            ),
          ],
        ],
      ),
    );
  }

  Widget _line(SongList list, Work work) {
    final present =
        _added.contains(work.id) ||
        list.works.contains(work.id) && !_removed.contains(work.id);
    return Semantics(
      checked: present,
      child: WorkRow(
        work,
        trailing: SongMark(present),
        onTap: () {
          if (!busy) _toggle(list, work.id);
        },
      ),
    );
  }
}
