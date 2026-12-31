import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart'
    show AppLifecycleListener, AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/storage/database.dart';
import '../../core/text.dart';
import '../auth/session.dart';
import 'models.dart';

typedef WorkPage = ({List<Work> works, int total});

/// Recherche de chants. Deux recherches égales partagent le même résultat.
typedef WorkQuery = ({
  String search,
  String? kind,
  String? voice,
  String? category,
  bool recent,
});

/// Seul endroit qui sait d'où viennent les chants : toujours de la mémoire du
/// téléphone, que `update` complète avec ce qui a changé sur le serveur.
class LibraryRepository {
  const LibraryRepository(this._api, this._db, {this.scores = true});

  final ApiClient _api;
  final AppDatabase _db;

  /// Faux : les fiches sont rendues sans leurs partitions.
  final bool scores;

  Map<String, dynamic> _sheet(SongRow row) {
    final json = jsonDecode(row.sheet) as Map<String, dynamic>;
    if (scores) return json;
    final versions = [
      for (final version in (json['versions'] as List).cast<Map>())
        {
          ...version.cast<String, dynamic>(),
          'resources': [
            for (final resource in version['resources'] as List)
              if ((resource as Map)['kind'] != 'SCORE') resource,
          ],
        },
    ];
    final filled = versions.where((v) => (v['resources'] as List).isNotEmpty);
    return {
      ...json,
      'score': <String>[],
      'versions': [...(filled.isEmpty ? versions.take(1) : filled)],
    };
  }

  static Expression<bool> _has(Expression<String> column, String part) =>
      FunctionCallExpression<int>('instr', [
        column,
        Variable(part),
      ]).isBiggerThanValue(0);

  /// Mêmes règles que `WorkListView` côté serveur.
  Future<WorkPage> works(
    WorkQuery query, {
    int from = 0,
    int count = 30,
  }) async {
    final songs = _db.songs;
    final search = normalize(query.search);
    final (kind: asked, :voice, :category, search: _, recent: _) = query;
    // Une voix qui n'a qu'une partition ne se trouve que si on peut la lire.
    final kind = asked ?? (scores || voice == null ? null : 'AUDIO');
    final label = category == null
        ? null
        : await (_db.select(_db.categories)
                ..where((row) => row.id.equals(category)))
              .map((row) => row.label)
              .getSingleOrNull();
    final filter = Expression.and([
      for (final word in search.split(' '))
        if (word.isNotEmpty) _has(songs.words, word),
      if (kind != null || voice != null)
        _has(
          songs.marks,
          '${kind == null ? '' : ' $kind'}:${voice == null ? '' : '$voice '}',
        ),
      if (category != null) songs.category.equals(label ?? ''),
    ], ifEmpty: const Constant(true));
    final rows =
        await (_db.select(songs)
              ..where((_) => filter)
              ..orderBy([
                // L'identifiant commence par la date de création.
                if (query.recent) (row) => OrderingTerm.desc(row.id),
                // Les titres qui commencent par la recherche passent devant.
                if (search.isNotEmpty)
                  (row) => OrderingTerm.desc(
                    FunctionCallExpression<int>('instr', [
                      row.titleKey,
                      Variable(search),
                    ]).equals(1),
                  ),
                (row) => OrderingTerm.asc(row.titleKey),
                (row) => OrderingTerm.asc(row.id),
              ])
              ..limit(count, offset: from))
            .get();
    final total = countAll();
    final counted = _db.selectOnly(songs)
      ..addColumns([total])
      ..where(filter);
    return (
      works: [for (final row in rows) Work.fromJson(_sheet(row))],
      total: (await counted.getSingle()).read(total)!,
    );
  }

  Future<WorkDetail?> work(String id) async {
    final row = await (_db.select(
      _db.songs,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    return row == null ? null : WorkDetail.fromJson(_sheet(row));
  }

  /// Les chants demandés qui existent encore, dans le même ordre.
  Future<List<Work>> worksOf(List<String> ids) async {
    final rows = await (_db.select(
      _db.songs,
    )..where((row) => row.id.isIn(ids))).get();
    final found = {for (final row in rows) row.id: Work.fromJson(_sheet(row))};
    return [for (final id in ids) ?found[id]];
  }

  /// Tous les chants connus.
  Future<List<String>> ids() => (_db.selectOnly(
    _db.songs,
  )..addColumns([_db.songs.id])).map((row) => row.read(_db.songs.id)!).get();

  /// Sans réseau : les chants connus dont le titre contient l'autre.
  Future<List<Map<String, dynamic>>> similar(String title) async {
    final wanted = normalize(title);
    if (wanted.isEmpty) return const [];
    bool close(String other) =>
        other == wanted ||
        other.length > 4 &&
            wanted.length > 4 &&
            (other.contains(wanted) || wanted.contains(other));
    final songs = _db.songs;
    final keys = await (_db.selectOnly(
      songs,
    )..addColumns([songs.id, songs.titleKey])).get();
    final found = await worksOf(
      [
        for (final row in keys)
          if (close(row.read(songs.titleKey)!)) row.read(songs.id)!,
      ].take(5).toList(),
    );
    return [
      for (final work in found) {'work': work.id, 'title': work.title},
    ];
  }

  Future<List<CategoryRow>> categories() => (_db.select(
    _db.categories,
  )..orderBy([(row) => OrderingTerm.asc(row.position)])).get();

  /// Numéro du dernier changement reçu, ou rien si ce serveur est nouveau.
  Future<int?> lastChange() =>
      (_db.select(_db.syncStates)..where((row) => row.server.equals(apiUrl)))
          .map((row) => row.seq)
          .getSingleOrNull();

  /// Va chercher ce qui a changé. `onChange` est appelé dès qu'une partie est
  /// rangée : coupée en route, la mise à jour reprendra à cet endroit.
  Future<void> update(void Function() onChange) async {
    var since = await lastChange();
    var more = true;
    while (more) {
      final json = await _api.get('works/changes/', {
        'since': '${since ?? 0}',
      }) as Map<String, dynamic>;
      final seq = json['seq'] as int;
      final works = (json['works'] as List).cast<Map<String, dynamic>>();
      final removed = (json['removed'] as List).cast<String>();
      final reset = since == null || json['reset'] as bool;
      if (reset || works.isNotEmpty || removed.isNotEmpty) {
        await _store(seq, works, removed, reset);
        onChange();
      }
      more = json['more'] as bool && (reset || seq > since);
      since = seq;
    }
    if (await _updateCategories()) onChange();
  }

  Future<void> _store(
    int seq,
    List<Map<String, dynamic>> works,
    List<String> removed,
    bool reset,
  ) => _db.transaction(() async {
    if (reset) {
      await _db.delete(_db.songs).go();
      await _db.delete(_db.syncStates).go();
    }
    await (_db.delete(_db.songs)..where((row) => row.id.isIn(removed))).go();
    await _db.batch(
      (batch) => batch.insertAllOnConflictUpdate(_db.songs, [
        for (final work in works) _row(work),
      ]),
    );
    await _db
        .into(_db.syncStates)
        .insertOnConflictUpdate(SyncRow(server: apiUrl, seq: seq));
  });

  static SongRow _row(Map<String, dynamic> json) {
    final work = WorkDetail.fromJson(json);
    final resources = [for (final v in work.versions) ...v.resources];
    return SongRow(
      id: work.id,
      titleKey: normalize(work.title),
      category: work.category,
      words: normalize(
        [
          work.title,
          work.author,
          work.composer,
          ...work.aliases,
          for (final resource in resources) resource.text,
        ].join(' '),
      ),
      marks:
          ' ${{
            for (final r in resources) ...[
              '${r.kind}:${r.voice}',
              // Chercher Soprano trouve aussi Soprano 1.
              '${r.kind}:${r.part.family}',
            ],
          }.join(' ')} ',
      sheet: jsonEncode(json),
    );
  }

  Future<bool> _updateCategories() async {
    final rows = [
      for (final (index, json)
          in (await _api.get('categories/') as List)
              .cast<Map<String, dynamic>>()
              // Un administrateur reçoit aussi les catégories masquées.
              .where((json) => json['is_hidden'] != true)
              .indexed)
        CategoryRow(
          id: json['id'] as String,
          label: json['label'] as String,
          position: index,
        ),
    ];
    final known = await categories();
    if (known.length == rows.length && known.every(rows.contains)) return false;
    await _db.transaction(() async {
      await _db.delete(_db.categories).go();
      await _db.batch((batch) => batch.insertAll(_db.categories, rows));
    });
    return true;
  }
}

final libraryProvider = Provider(
  (ref) => LibraryRepository(
    ref.watch(apiProvider),
    ref.watch(databaseProvider),
    scores: ref.watch(seesScoresProvider),
  ),
);

/// Met la mémoire à jour à l'ouverture, à chaque retour dans l'application ou du
/// réseau, puis régulièrement : personne n'a à recharger.
/// Sa valeur change quand les chants changent : les écrans se relisent alors.
class CatalogueController extends Notifier<int> {
  Future<void>? _running;

  /// Sur un téléphone, plus rare : cela use un peu de batterie et de données.
  static const _every = Duration(seconds: kIsWeb ? 20 : 60);

  @override
  int build() {
    final listener = AppLifecycleListener(onResume: _quietly);
    final timer = Timer.periodic(_every, (_) {
      final screen = WidgetsBinding.instance.lifecycleState;
      if (screen == null || screen == AppLifecycleState.resumed) _quietly();
    });
    ref
      ..onDispose(listener.dispose)
      ..onDispose(timer.cancel)
      ..listen(networkProvider, (before, now) {
        if (before?.value == Network.none && now.value != Network.none) {
          _quietly();
        }
      });
    Future.microtask(_quietly);
    return 0;
  }

  /// Une seule mise à jour à la fois, partagée par tous ceux qui l'attendent.
  Future<void> refresh() => _running ??= ref
      .read(libraryProvider)
      .update(() {
        if (ref.mounted) state++;
      })
      .then((_) {
        if (ref.mounted) ref.read(catalogueCheckedProvider.notifier).tell();
      })
      .whenComplete(() => _running = null);

  /// Attend le réseau seulement si ce téléphone n'a encore jamais rien reçu.
  Future<void> ready() async {
    if (await ref.read(libraryProvider).lastChange() == null) await refresh();
  }

  Future<void> _quietly() async {
    if (!ref.mounted) return;
    try {
      await refresh();
    } on ApiException {
      // Sans réseau, les chants gardés restent affichés.
    }
  }
}

final catalogueProvider = NotifierProvider<CatalogueController, int>(
  CatalogueController.new,
);

/// Compte les mises à jour allées jusqu'au bout : alors seulement, un chant
/// absent de la mémoire a vraiment été retiré.
class CatalogueChecked extends Notifier<int> {
  @override
  int build() => 0;

  void tell() => state++;
}

final catalogueCheckedProvider = NotifierProvider<CatalogueChecked, int>(
  CatalogueChecked.new,
);

final categoriesProvider = FutureProvider.autoDispose((ref) {
  ref.watch(catalogueProvider);
  return ref.watch(libraryProvider).categories();
});

final workProvider = FutureProvider.autoDispose.family<WorkDetail, String>((
  ref,
  id,
) async {
  ref.watch(catalogueProvider);
  final library = ref.watch(libraryProvider);
  final catalogue = ref.read(catalogueProvider.notifier);
  await catalogue.ready();
  var work = await library.work(id);
  if (work == null) {
    // Peut-être un chant tout neuf, ouvert par une adresse.
    await catalogue.refresh();
    work = await library.work(id);
  }
  return work ??
      (throw const ApiException(
        'Ce chant n’est plus disponible.',
        status: 404,
      ));
});

class WorkList {
  const WorkList(this.works, this.total);

  final List<Work> works;
  final int total;

  bool get more => works.length < total;
}

class WorkListController extends AsyncNotifier<WorkList> {
  WorkListController(this.query);

  static const _page = 30;

  final WorkQuery query;
  bool _loadingMore = false;

  @override
  Future<WorkList> build() async {
    ref.watch(catalogueProvider);
    final library = ref.watch(libraryProvider);
    // Une mise à jour ne doit pas raccourcir une liste déjà déroulée.
    final shown = state.value?.works.length ?? 0;
    await ref.read(catalogueProvider.notifier).ready();
    final page = await library.works(
      query,
      count: shown > _page ? shown : _page,
    );
    return WorkList(page.works, page.total);
  }

  Future<void> loadMore() async {
    final now = state.value;
    if (now == null || !now.more || _loadingMore || state.isLoading) return;
    _loadingMore = true;
    try {
      final next = await ref
          .read(libraryProvider)
          .works(query, from: now.works.length);
      // Une mise à jour arrivée entre-temps a déjà relu la liste.
      if (!ref.mounted || !identical(state.value, now)) return;
      state = AsyncData(WorkList([...now.works, ...next.works], next.total));
    } finally {
      _loadingMore = false;
    }
  }
}

final workListProvider = AsyncNotifierProvider.autoDispose
    .family<WorkListController, WorkList, WorkQuery>(WorkListController.new);
