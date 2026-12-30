import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/keys.dart';
import '../../core/storage/database.dart';
import '../auth/session.dart';
import '../library/models.dart';
import '../library/repository.dart';

const _months = [
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', //
  'septembre', 'octobre', 'novembre', 'décembre',
];

/// « 3 janvier 2027 »
String writeDay(DateTime d) =>
    '${d.day == 1 ? '1er' : d.day} ${_months[d.month - 1]} ${d.year}';

/// Une playlist personnelle, ou les chants d'une activité.
class SongList {
  SongList(this.json);

  final Map<String, dynamic> json;

  /// L'adresse des favoris dans l'application, même s'ils sont vides.
  static const favorites = 'favorites';

  String get id => json['id'] as String;
  bool get isActivity => json['kind'] == 'ACTIVITY';
  bool get isFavorites => json['kind'] == 'FAVORITE';
  String get title => json['title'] as String;
  DateTime? get date => DateTime.tryParse(json['date'] as String? ?? '');
  bool get shared => json['is_shared'] as bool;
  String get owner => json['owner'] as String;
  bool get mine => json['mine'] as bool;
  List<String> get works => (json['works'] as List).cast();

  String? get day => date == null ? null : writeDay(date!);

  SongList withWorks(List<String> works) => SongList({...json, 'works': works});
}

/// Les prochaines activités d'abord, puis celles sans date, puis les passées.
List<SongList> byDate(Iterable<SongList> lists, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  int rank(SongList list) => switch (list.date) {
    null => 1,
    final date => date.isBefore(today) ? 2 : 0,
  };
  return lists.toList()..sort((a, b) {
    final (first, second) = (rank(a), rank(b));
    if (first != second || first == 1) return first.compareTo(second);
    return first == 0 ? a.date!.compareTo(b.date!) : b.date!.compareTo(a.date!);
  });
}

/// Un changement fait sur le téléphone, en JSON : « create », « edit »,
/// « delete », « put » (un chant dans une liste) ou « love » (le cœur).
typedef _Change = Map<String, dynamic>;

/// Les listes du membre connecté. Tout se fait aussi sans réseau : l'écran
/// change aussitôt, et chaque changement attend sur le téléphone que le serveur
/// le reçoive. L'envoyer deux fois ne change rien.
class ListsController extends AsyncNotifier<List<SongList>> {
  /// Au-delà, on n'attend plus la réponse : le changement partira plus tard.
  static const _patience = Duration(seconds: 3);

  String? _member;

  /// Ce que le serveur a confirmé, et ce qu'il n'a pas encore reçu.
  List<SongList> _confirmed = const [];
  final _waiting = <_Change>[];

  /// Qui attend la réponse à un changement.
  final _answers = Map<_Change, Completer<ApiException?>>.identity();
  Future<void>? _sending;
  int _changes = 0;

  ApiClient get _api => ref.read(apiProvider);
  AppDatabase get _db => ref.read(databaseProvider);
  List<SongList> get _shown => _waiting.fold(_confirmed, _apply);

  @override
  Future<List<SongList>> build() async {
    // Une reconnexion envoie ce qui attendait et relit les listes.
    final (member, _) = ref.watch(
      sessionProvider.select((s) => (s.member?.id, s.expired)),
    );
    if (member == null) {
      _open(null);
      return const [];
    }
    // Une activité partagée par un autre arrive aussi toute seule.
    ref.listen(catalogueCheckedProvider, (_, _) => refreshQuietly());
    if (member != _member) {
      final kept = await _db.readSheet('lists:$member');
      final waiting = await _db.readSheet('lists-waiting:$member');
      if (!ref.mounted) return const [];
      _open(member);
      if (waiting != null) {
        _waiting.addAll((jsonDecode(waiting) as List).cast());
      }
      if (kept == null) {
        _confirmed = _parse(await _api.get('lists/'));
        await _keep(member);
        return _shown;
      }
      _confirmed = _parse(jsonDecode(kept));
    }
    Future.microtask(refreshQuietly);
    return _shown;
  }

  void _open(String? member) {
    _member = member;
    _confirmed = const [];
    _waiting.clear();
    _changes++;
  }

  static List<SongList> _parse(Object? json) => [
    for (final row in json! as List) SongList(row as Map<String, dynamic>),
  ];

  Future<void> _keep(String member) async {
    _changes++;
    await _db.keepSheet(
      'lists:$member',
      jsonEncode([for (final list in _confirmed) list.json]),
    );
  }

  Future<void> _keepWaiting(String member) =>
      _db.keepSheet('lists-waiting:$member', jsonEncode(_waiting));

  Future<void> refresh() async {
    final member = _member;
    if (member == null) return;
    await _send();
    final changes = _changes;
    final lists = _parse(await _api.get('lists/'));
    // Une réponse arrivée entre-temps est plus récente que cette lecture.
    if (!ref.mounted || changes != _changes || member != _member) return;
    _confirmed = lists;
    state = AsyncData(_shown);
    await _keep(member);
  }

  Future<void> refreshQuietly() async {
    try {
      if (ref.mounted) await refresh();
    } on ApiException {
      // Sans réseau, les listes gardées restent affichées.
    }
  }

  /// Montre le changement, le garde, puis l'envoie. Un refus du serveur lève
  /// une [ApiException] ; l'absence de réseau, jamais.
  Future<void> _do(_Change change) async {
    final member = _member!;
    _waiting.add(change);
    state = AsyncData(_shown);
    final answer = _answers[change] = Completer();
    await _keepWaiting(member);
    unawaited(_send());
    final refused = await answer.future.timeout(
      _patience,
      onTimeout: () => null,
    );
    _answers.remove(change);
    if (refused != null) throw refused;
  }

  Future<void> _send() =>
      _sending ??= _sendAll().whenComplete(() => _sending = null);

  /// Un changement après l'autre, dans l'ordre où ils ont été faits.
  Future<void> _sendAll() async {
    while (ref.mounted && _waiting.isNotEmpty) {
      final member = _member!;
      final change = _waiting.first;
      dynamic answer;
      ApiException? refused;
      try {
        answer = await _request(change);
      } on ApiException catch (error) {
        final status = error.status ?? 0;
        if (status < 400 ||
            status >= 500 ||
            const {401, 408, 426, 429}.contains(status)) {
          // Rien n'est perdu : ce sera pour plus tard.
          for (final waiting in _answers.values) {
            if (!waiting.isCompleted) waiting.complete(null);
          }
          return;
        }
        final gone = change['do'] == 'delete' && status == 404;
        if (!gone) refused = error;
      }
      if (!ref.mounted || member != _member) return;
      final id = change['id'];
      if (refused == null) {
        _confirmed = answer == null
            ? _apply(_confirmed, change)
            : _place(_confirmed, SongList(answer as Map<String, dynamic>));
        _waiting.remove(change);
      } else {
        // Une liste refusée emporte ce qu'on a fait dedans.
        _waiting.removeWhere(
          (other) =>
              identical(other, change) ||
              change['do'] == 'create' && other['id'] == id,
        );
      }
      state = AsyncData(_shown);
      await _keep(member);
      await _keepWaiting(member);
      final asking = _answers[change];
      if (asking != null && !asking.isCompleted) {
        asking.complete(refused);
      } else if (refused != null && ref.mounted) {
        ref.read(listsRefusedProvider.notifier).say();
      }
    }
  }

  Future<dynamic> _request(_Change change) {
    final json = (change['json'] as Map?)?.cast<String, dynamic>();
    final list = 'lists/${change['id']}/';
    return switch (change['do']) {
      'create' => _api.post('lists/', {'id': change['id'], ...json!}),
      'edit' => _api.patch(list, json!),
      'delete' => _api.delete(list),
      _ => () {
        final path = change['do'] == 'love'
            ? 'favorites/${change['work']}/'
            : '${list}works/${change['work']}/';
        return change['on'] as bool ? _api.put(path) : _api.delete(path);
      }(),
    };
  }

  /// La réponse du serveur prend la place de la liste, ou s'ajoute devant.
  static List<SongList> _place(List<SongList> lists, SongList changed) {
    bool same(SongList list) =>
        list.id == changed.id || list.isFavorites && changed.isFavorites;
    return lists.any(same)
        ? [for (final list in lists) same(list) ? changed : list]
        : [changed, ...lists];
  }

  /// Ce que le changement donne à l'écran.
  List<SongList> _apply(List<SongList> lists, _Change change) {
    final json = (change['json'] as Map?)?.cast<String, dynamic>();
    final (id, work) = (change['id'], change['work'] as String?);
    SongList blank(Map<String, dynamic> json) => SongList({
      'date': null,
      'is_shared': false,
      'owner': '',
      'mine': true,
      'works': const <String>[],
      ...json,
    });
    List<SongList> of(SongList Function(SongList list) turn) => [
      for (final list in lists) list.id == id ? turn(list) : list,
    ];
    switch (change['do']) {
      case 'create':
        return _place(lists, blank({'id': id, ...json!}));
      case 'edit':
        return of((list) => SongList({...list.json, ...json!}));
      case 'delete':
        return [
          for (final list in lists)
            if (list.id != id) list,
        ];
      case 'put':
        return of((list) {
          final present = list.works.contains(work);
          if (present == change['on']) return list;
          return list.withWorks([
            for (final id in list.works)
              if (id != work) id,
            if (!present) work!,
          ]);
        });
      default:
        final now =
            lists.where((list) => list.isFavorites).firstOrNull ??
            blank({
              'id': SongList.favorites,
              'kind': 'FAVORITE',
              'title': 'Favoris',
            });
        return _place(
          lists,
          now.withWorks([
            if (change['on'] as bool) work!, // le dernier aimé d'abord
            for (final id in now.works)
              if (id != work) id,
          ]),
        );
    }
  }

  Future<SongList> create(Map<String, dynamic> json) async {
    final id = newKey();
    await _do({'do': 'create', 'id': id, 'json': json});
    return _shown.firstWhere((list) => list.id == id);
  }

  Future<void> edit(SongList list, Map<String, dynamic> json) =>
      _do({'do': 'edit', 'id': list.id, 'json': json});

  Future<void> delete(SongList list) => _do({'do': 'delete', 'id': list.id});

  Future<void> reorder(SongList list, List<String> works) =>
      edit(list, {'works': works});

  /// Le cœur. La liste des favoris se crée au premier.
  Future<void> love(String work, {required bool loved}) =>
      _do({'do': 'love', 'work': work, 'on': loved});

  /// Ajoute ou retire un chant.
  Future<void> put(SongList list, String work, {required bool present}) =>
      _do({'do': 'put', 'id': list.id, 'work': work, 'on': present});
}

/// Change quand le serveur a refusé un changement fait plus tôt, sans réseau.
class ListsRefused extends Notifier<int> {
  @override
  int build() => 0;

  void say() => state++;
}

final listsRefusedProvider = NotifierProvider<ListsRefused, int>(
  ListsRefused.new,
);

final listsProvider = AsyncNotifierProvider<ListsController, List<SongList>>(
  ListsController.new,
);

/// Les chants d'une liste encore disponibles, dans l'ordre. La clé est la suite
/// de leurs identifiants.
final listSongsProvider = FutureProvider.autoDispose.family<List<Work>, String>(
  (ref, ids) async {
    ref.watch(catalogueProvider);
    return ref.watch(libraryProvider).worksOf(ids.split(','));
  },
);
