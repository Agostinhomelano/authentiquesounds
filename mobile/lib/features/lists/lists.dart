import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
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

/// Les listes du membre connecté. Elles se lisent sans réseau, mais se
/// modifient sur le serveur.
class ListsController extends AsyncNotifier<List<SongList>> {
  /// Ce que le serveur a confirmé. L'écran peut être un peu en avance.
  List<SongList> _confirmed = const [];
  Future<void> _last = Future.value();
  int _pending = 0;
  int _changes = 0;

  ApiClient get _api => ref.read(apiProvider);
  AppDatabase get _db => ref.read(databaseProvider);

  @override
  Future<List<SongList>> build() async {
    final member = ref.watch(sessionProvider.select((s) => s.member?.id));
    _confirmed = const [];
    _changes++;
    if (member == null) return const [];
    final kept = await _db.readSheet('lists:$member');
    if (!ref.mounted) return const [];
    if (kept == null) return _fetch(member);
    Future.microtask(refreshQuietly);
    return _confirmed = _parse(jsonDecode(kept));
  }

  static List<SongList> _parse(Object? json) => [
    for (final row in json! as List) SongList(row as Map<String, dynamic>),
  ];

  Future<List<SongList>> _fetch(String member) async {
    final lists = _parse(await _api.get('lists/'));
    await _confirm(lists, member);
    return lists;
  }

  Future<void> _confirm(List<SongList> lists, String member) async {
    if (!ref.mounted || ref.read(sessionProvider).member?.id != member) return;
    _confirmed = lists;
    _changes++;
    await _db.keepSheet(
      'lists:$member',
      jsonEncode([for (final list in lists) list.json]),
    );
  }

  Future<void> refresh() async {
    final member = ref.read(sessionProvider).member?.id;
    if (member == null) return;
    final changes = _changes;
    final lists = _parse(await _api.get('lists/'));
    // Une modification faite entre-temps est plus récente que cette lecture.
    if (!ref.mounted || changes != _changes || _pending > 0) return;
    await _confirm(lists, member);
    if (ref.mounted && _pending == 0) state = AsyncData(_confirmed);
  }

  Future<void> refreshQuietly() async {
    try {
      if (ref.mounted) await refresh();
    } on ApiException {
      // Sans réseau, les listes gardées restent affichées.
    }
  }

  /// Envoie les changements l'un après l'autre. L'écran montre `shown` tout de
  /// suite, puis revient à ce que le serveur a accepté.
  Future<T> _change<T>(
    Future<T> Function() send,
    List<SongList> Function(List<SongList> lists, T answer) apply, {
    List<SongList> Function(List<SongList> lists)? shown,
  }) async {
    final member = ref.read(sessionProvider).member!.id;
    if (shown != null) state = AsyncData(shown(state.value ?? _confirmed));
    _pending++;
    final before = _last;
    final done = Completer<void>();
    _last = done.future;
    try {
      await before;
      final answer = await send();
      await _confirm(apply(_confirmed, answer), member);
      return answer;
    } finally {
      _pending--;
      done.complete();
      if (ref.mounted && _pending == 0) state = AsyncData(_confirmed);
    }
  }

  static List<SongList> _replace(List<SongList> lists, SongList changed) => [
    for (final list in lists) list.id == changed.id ? changed : list,
  ];

  Future<SongList> create(Map<String, dynamic> json) => _change(
    () async =>
        SongList(await _api.post('lists/', json) as Map<String, dynamic>),
    (lists, answer) => [answer, ...lists],
  );

  Future<SongList> edit(SongList list, Map<String, dynamic> json) => _change(
    () async => SongList(
      await _api.patch('lists/${list.id}/', json) as Map<String, dynamic>,
    ),
    _replace,
  );

  Future<void> delete(SongList list) => _change(
    () => _api.delete('lists/${list.id}/'),
    (lists, _) => [
      for (final other in lists)
        if (other.id != list.id) other,
    ],
  );

  Future<SongList> reorder(SongList list, List<String> works) => _change(
    () async => SongList(
      await _api.patch('lists/${list.id}/', {'works': works})
          as Map<String, dynamic>,
    ),
    _replace,
    shown: (lists) => _replace(lists, list.withWorks(works)),
  );

  /// Le cœur. La liste des favoris se crée au premier.
  Future<SongList> love(String work, {required bool loved}) {
    final path = 'favorites/$work/';
    List<SongList> place(List<SongList> lists, SongList changed) => [
      changed,
      for (final list in lists)
        if (!list.isFavorites) list,
    ];
    return _change(
      () async => SongList(
        await (loved ? _api.put(path) : _api.delete(path))
            as Map<String, dynamic>,
      ),
      place,
      shown: (lists) {
        final now =
            lists.where((list) => list.isFavorites).firstOrNull ??
            SongList(const {
              'id': SongList.favorites,
              'kind': 'FAVORITE',
              'title': 'Favoris',
              'date': null,
              'is_shared': false,
              'owner': '',
              'mine': true,
              'works': <String>[],
            });
        return place(
          lists,
          now.withWorks([
            if (loved) work,
            for (final id in now.works)
              if (id != work) id,
          ]),
        );
      },
    );
  }

  /// Ajoute ou retire un chant.
  Future<SongList> put(SongList list, String work, {required bool present}) {
    final path = 'lists/${list.id}/works/$work/';
    return _change(
      () async => SongList(
        await (present ? _api.put(path) : _api.delete(path))
            as Map<String, dynamic>,
      ),
      _replace,
      shown: (lists) => [
        for (final other in lists)
          other.id == list.id
              ? other.withWorks([
                  for (final id in other.works)
                    if (id != work) id,
                  if (present) work,
                ])
              : other,
      ],
    );
  }
}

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
