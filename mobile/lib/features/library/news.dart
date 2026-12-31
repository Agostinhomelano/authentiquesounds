import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app.dart';
import '../../core/storage/database.dart';
import '../admin/paged.dart';
import '../auth/session.dart';
import '../lists/lists.dart';
import '../lists/lists_pages.dart';
import '../people/leader_requests.dart';
import '../update/update.dart';
import 'repository.dart';

/// Ce qui est arrivé depuis la dernière visite : des chants, et des événements
/// partagés par d'autres.
class News {
  const News({
    this.songs = const {},
    this.events = const {},
    this.unseenSongs = const {},
    this.unseenEvents = const {},
  });

  /// Marqués « Nouveau » jusqu'à ce qu'on les ouvre, ou pendant deux semaines.
  final Set<String> songs;
  final Set<String> events;

  /// Comptés sur l'onglet jusqu'à ce qu'on y passe.
  final Set<String> unseenSongs;
  final Set<String> unseenEvents;
}

/// Retient sur l'appareil ce que chaque compte a déjà vu. Rien n'est envoyé.
class NewsController extends Notifier<News> {
  static const _fresh = Duration(days: 14);

  String _name = '';

  /// Pour chaque identifiant, l'heure d'arrivée. Zéro : ancien ou ouvert.
  /// Rien du tout : première visite, tout est considéré comme connu.
  Map<String, int>? _songs;
  Map<String, int>? _events;
  final _unseenSongs = <String>{};
  final _unseenEvents = <String>{};
  Future<void> _ready = Future.value();

  @override
  News build() {
    _name =
        'news:${ref.watch(sessionProvider.select((s) => s.member?.id)) ?? ''}';
    _songs = _events = null;
    _unseenSongs.clear();
    _unseenEvents.clear();
    _ready = _open(_name);
    ref
      // Seulement après une mise à jour complète de la bibliothèque.
      ..listen(catalogueCheckedProvider, (_, _) => unawaited(_checkSongs()))
      ..listen(listsProvider, (_, lists) {
        if (!lists.isLoading && lists.hasValue) unawaited(_checkEvents());
      }, fireImmediately: true)
      ..listen(eventsShownProvider, (_, _) => look());
    final delegate = ref.watch(routerProvider).routerDelegate;
    delegate.addListener(look);
    ref.onDispose(() => delegate.removeListener(look));
    return const News();
  }

  Future<void> _open(String name) async {
    final kept = await ref.read(databaseProvider).readSheet(name);
    if (kept == null || !ref.mounted || name != _name) return;
    try {
      final json = jsonDecode(kept) as Map<String, dynamic>;
      _songs = (json['songs'] as Map?)?.cast();
      _events = (json['events'] as Map?)?.cast();
      _unseenSongs.addAll((json['unseen_songs'] as List).cast());
      _unseenEvents.addAll((json['unseen_events'] as List).cast());
      Future.microtask(() {
        if (ref.mounted && name == _name) _show();
      });
    } on Object {
      // Illisible : on repart de ce qui est là aujourd'hui.
      _songs = _events = null;
    }
  }

  Future<void> _checkSongs() async {
    final name = _name;
    await _ready;
    if (!ref.mounted) return;
    final ids = await ref.read(libraryProvider).ids();
    if (!ref.mounted || name != _name) return;
    if (_arrived(ids, _songs, _unseenSongs) case final songs?) {
      _songs = songs;
      _keep();
    }
  }

  Future<void> _checkEvents() async {
    final name = _name;
    await _ready;
    if (!ref.mounted || name != _name || name == 'news:') return;
    final lists = ref.read(listsProvider);
    if (lists.isLoading || !lists.hasValue) return;
    final ids = [
      for (final list in lists.value!)
        if (list.isActivity && !list.mine) list.id,
    ];
    if (_arrived(ids, _events, _unseenEvents) case final events?) {
      _events = events;
      _keep();
    }
  }

  /// Ajoute ce qu'on ne connaissait pas. Rien si tout est déjà connu.
  static Map<String, int>? _arrived(
    List<String> ids,
    Map<String, int>? known,
    Set<String> unseen,
  ) {
    if (known == null) return {for (final id in ids) id: 0};
    final fresh = [
      for (final id in ids)
        if (!known.containsKey(id)) id,
    ];
    // Un chant retiré ne compte plus.
    final gone = unseen.difference(ids.toSet());
    if (fresh.isEmpty && gone.isEmpty) return null;
    unseen
      ..removeAll(gone)
      ..addAll(fresh);
    final now = DateTime.now().millisecondsSinceEpoch;
    return {...known, for (final id in fresh) id: now};
  }

  /// Un chant que ce membre vient d'envoyer n'est pas nouveau pour lui.
  Future<void> mine(String work) async {
    final name = _name;
    await _ready;
    if (!ref.mounted || name != _name || _songs == null) return;
    _songs = {..._songs!, work: 0};
    _unseenSongs.remove(work);
    _keep();
  }

  /// La page affichée compte comme vue.
  void look() {
    // Une page peut s'ouvrir pendant que l'écran se dessine.
    Future.microtask(() {
      if (ref.mounted && _mark()) _keep();
    });
  }

  bool _mark() {
    final here = openedPages(ref.read(routerProvider)).lastOrNull ?? '';
    var changed = false;
    if (here == '/library' && _unseenSongs.isNotEmpty) {
      _unseenSongs.clear();
      changed = true;
    }
    if (here == '/lists' &&
        ref.read(eventsShownProvider) &&
        _unseenEvents.isNotEmpty) {
      _unseenEvents.clear();
      changed = true;
    }
    for (final (prefix, known, unseen) in [
      ('/song/', _songs, _unseenSongs),
      ('/lists/', _events, _unseenEvents),
    ]) {
      if (!here.startsWith(prefix)) continue;
      final id = here.substring(prefix.length);
      if (unseen.remove(id)) changed = true;
      if ((known?[id] ?? 0) == 0) continue;
      known![id] = 0;
      changed = true;
    }
    return changed;
  }

  void _keep() {
    _mark();
    _show();
    unawaited(
      ref
          .read(databaseProvider)
          .keepSheet(
            _name,
            jsonEncode({
              'songs': _songs,
              'events': _events,
              'unseen_songs': [..._unseenSongs],
              'unseen_events': [..._unseenEvents],
            }),
          )
          // Appareil plein : ces chants seront signalés une deuxième fois.
          .catchError((Object _) {}),
    );
  }

  void _show() {
    final oldest = DateTime.now().subtract(_fresh).millisecondsSinceEpoch;
    Set<String> fresh(Map<String, int>? known) => {
      for (final MapEntry(:key, :value) in (known ?? const {}).entries)
        if (value > oldest) key,
    };
    state = News(
      songs: fresh(_songs),
      events: fresh(_events),
      unseenSongs: {..._unseenSongs},
      unseenEvents: {..._unseenEvents},
    );
  }
}

final newsProvider = NotifierProvider<NewsController, News>(NewsController.new);

const _tasks = ['reports/', 'duplicates/'];

/// Ce qui attend une réponse : demandes, signalements, doublons, et la
/// nouvelle version. L'accueil montre chacun d'eux.
final tasksCountProvider = Provider.autoDispose<int>((ref) {
  final admin = ref.watch(
    sessionProvider.select((s) => s.member?.isAdministrator ?? false),
  );
  return (ref.watch(leaderRequestsProvider).value?.count ?? 0) +
      (ref.watch(updateProvider).release == null ? 0 : 1) +
      [
        if (admin)
          for (final path in _tasks)
            ref.watch(pagedProvider((path: path, pages: 1))).value?.count ?? 0,
      ].fold(0, (a, b) => a + b);
});

/// Relit de temps en temps ce qui attend un dirigeant : personne n'a à
/// recharger la page.
final tasksRefreshProvider = Provider<void>((ref) {
  var last = DateTime.now();
  ref.listen(catalogueCheckedProvider, (_, _) {
    final member = ref.read(sessionProvider).member;
    final now = DateTime.now();
    if (member == null ||
        !member.canPublish ||
        now.difference(last) < const Duration(minutes: 3)) {
      return;
    }
    last = now;
    ref.invalidate(leaderRequestsProvider);
    if (!member.isAdministrator) return;
    for (final path in _tasks) {
      ref.invalidate(pagedProvider((path: path, pages: 1)));
    }
  });
});

/// Le nombre à montrer sur chaque onglet.
final badgesProvider = Provider.autoDispose<Map<String, int>>((ref) {
  final news = ref.watch(newsProvider);
  return {
    '/home': ref.watch(tasksCountProvider),
    '/library': news.unseenSongs.length,
    '/lists': news.unseenEvents.length,
  };
});
