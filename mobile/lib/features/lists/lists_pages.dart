import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../library/covers.dart';
import '../library/home_page.dart';
import '../library/models.dart';
import '../library/repository.dart';
import '../library/work_widgets.dart';
import '../player/mini_player.dart';
import '../player/player.dart';
import 'list_sheets.dart';
import 'lists.dart';

/// Relit les listes et les chants : une activité peut avoir un chant tout neuf.
Future<void> _refresh(BuildContext context, WidgetRef ref) => tryChange(
  context,
  () => Future.wait([
    ref.read(listsProvider.notifier).refresh(),
    ref.read(catalogueProvider.notifier).refresh(),
  ]),
);

class ListsPage extends ConsumerStatefulWidget {
  const ListsPage({super.key});

  @override
  ConsumerState<ListsPage> createState() => _ListsPageState();
}

class _ListsPageState extends ConsumerState<ListsPage> {
  bool _activities = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted) ref.read(listsProvider.notifier).refreshQuietly();
    });
  }

  Future<void> _create() async {
    final made = await openListForm(context, activity: _activities);
    if (made == null || !mounted) return;
    setState(() => _activities = made.isActivity);
    openPage(context, '/lists/${made.id}');
  }

  @override
  Widget build(BuildContext context) {
    final member = ref.watch(sessionProvider).member;
    return AppPage(
      bottom: ref.watch(playerProvider) == null ? null : const MiniPlayer(),
      onRefresh: member == null ? null : () => _refresh(context, ref),
      children: [
        Row(
          children: [
            Expanded(
              child: BackHeader(
                'Playlists',
                onBack: () => goBack(context, '/library'),
              ),
            ),
            if (member != null)
              RoundButton(
                'plus',
                'Créer une liste',
                _create,
                background: AppColors.amber,
                color: AppColors.ebony,
              ),
          ],
        ),
        const SizedBox(height: 18),
        if (member == null) ...[
          const InfoPanel(
            'Connecte-toi pour ranger tes chants dans des playlists et voir '
            'ceux des prochaines activités.',
          ),
          const SizedBox(height: 18),
          AppButton(
            'Se connecter',
            onPressed: () => openPage(context, '/login'),
          ),
        ] else ...[
          ChoiceStrip([
            ChoiceButton(
              'Mes playlists',
              !_activities,
              () => setState(() => _activities = false),
            ),
            ChoiceButton(
              'Activités',
              _activities,
              () => setState(() => _activities = true),
            ),
          ]),
          const SizedBox(height: 18),
          ..._content(),
        ],
      ],
    );
  }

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
          const Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: CircularProgressIndicator()),
          ),
      ];
    }
    final lists = all.value!.where((list) => list.isActivity == _activities);
    if (lists.isEmpty) {
      return [
        Text(
          _activities
              ? 'Aucune activité. Crée une liste pour un concert ou une '
                    'répétition, puis ajoute les chants à travailler.'
              : 'Aucune playlist. Crée la première pour les chants que tu '
                    'écoutes souvent ou que tu prépares.',
          style: body(15, 400, AppColors.textSoft),
        ),
      ];
    }
    return [
      for (final list
          in _activities ? byDate(lists, DateTime.now()) : lists.toList())
        _ListLine(list, key: ValueKey(list.id)),
    ];
  }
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

class ListPage extends ConsumerStatefulWidget {
  const ListPage(this.id, {super.key});

  final String id;

  @override
  ConsumerState<ListPage> createState() => _ListPageState();
}

class _ListPageState extends ConsumerState<ListPage> {
  bool _editing = false;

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

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(listsProvider);
    final list = all.value?.where((list) => list.id == widget.id).firstOrNull;
    return AppPage(
      bottom: ref.watch(playerProvider) == null ? null : const MiniPlayer(),
      onRefresh: () => _refresh(context, ref),
      children: [
        Row(
          children: [
            Expanded(
              child: BackHeader(
                list?.title ?? 'Liste',
                subtitle: list == null
                    ? null
                    : [
                        list.isActivity ? 'Activité' : 'Playlist',
                        ?list.day,
                        if (!list.mine)
                          'par ${list.owner}'
                        else if (list.shared)
                          'visible par tous',
                      ].join(' · '),
                onBack: () => goBack(context, '/lists'),
              ),
            ),
            if (list != null && list.mine)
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
          const Center(child: CircularProgressIndicator())
        else
          const InfoPanel('Cette liste n’est plus disponible.'),
      ],
    );
  }

  List<Widget> _content(SongList list) {
    final read = ref.watch(listSongsProvider(list.works.join(',')));
    final byId = {
      for (final song in read.value ?? _songs ?? const <Work>[]) song.id: song,
    };
    final songs = [for (final id in list.works) ?byId[id]];
    if (read.hasValue) _songs = read.value;
    return [
      if (list.mine) ...[
        AppButton(
          'Ajouter des chants',
          icon: 'plus',
          secondary: true,
          onPressed: () => openPage(context, '/lists/${list.id}/add'),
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
          if (list.mine && songs.isNotEmpty)
            LinkButton(
              _editing ? 'Terminé' : 'Ranger',
              () => setState(() => _editing = !_editing),
            ),
        ],
      ),
      if (songs.isEmpty)
        Text(
          list.mine
              ? 'Ajoute les chants ici, ou depuis la page d’un chant.'
              : 'Pas encore de chant dans cette liste.',
          style: body(15, 400, AppColors.textSoft),
        )
      else if (_editing && list.mine) ...[
        Text(
          'Fais glisser pour réordonner.',
          style: body(13.5, 400, AppColors.textSoft),
        ),
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: songs.length,
          onReorderItem: (from, to) => _move(list, songs, from, to),
          itemBuilder: (_, index) => _EditLine(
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
        for (final song in songs) WorkRow(song, key: ValueKey(song.id)),
    ];
  }
}

class _EditLine extends StatelessWidget {
  const _EditLine(this.song, this.index, this.onRemove, {super.key});

  final Work song;
  final int index;
  final VoidCallback onRemove;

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
          SongCover(song, size: 44, radius: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              song.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: body(15, 600),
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

class _AddSongsPageState extends ConsumerState<AddSongsPage> {
  String _search = '';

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
    return LoadMoreOnScroll(
      query,
      child: AppPage(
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
    final present = list.works.contains(work.id);
    return Semantics(
      checked: present,
      child: WorkRow(
        work,
        trailing: SongMark(present),
        onTap: () => tryChange(
          context,
          () => ref
              .read(listsProvider.notifier)
              .put(list, work.id, present: !present),
        ),
      ),
    );
  }
}
