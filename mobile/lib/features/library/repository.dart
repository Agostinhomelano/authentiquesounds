import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import 'models.dart';

typedef WorkPage = ({List<Work> works, int total, bool more});

/// Recherche de chants. Deux recherches égales partagent le même résultat.
typedef WorkQuery = ({
  String search,
  String? kind,
  String? voice,
  String? category,
  bool recent,
});

const allWorks = (
  search: '',
  kind: null,
  voice: null,
  category: null,
  recent: false,
);

/// Seul endroit qui sait d'où viennent les chants. La phase hors ligne y
/// remplacera le réseau par la base du téléphone, sans toucher aux écrans.
class LibraryRepository {
  const LibraryRepository(this._api);

  final ApiClient _api;

  Future<WorkPage> works(WorkQuery query, int page) async {
    final json = await _api.get('works/', {
      if (query.search.isNotEmpty) 'search': query.search,
      'kind': ?query.kind,
      'voice': ?query.voice,
      'category': ?query.category,
      if (query.recent) 'ordering': 'recent',
      if (page > 1) 'page': '$page',
    }) as Map<String, dynamic>;
    return (
      works: [
        for (final work in json['results'] as List)
          Work.fromJson(work as Map<String, dynamic>),
      ],
      total: json['count'] as int,
      more: json['next'] != null,
    );
  }

  Future<WorkDetail> work(String id) async =>
      WorkDetail.fromJson(await _api.get('works/$id/') as Map<String, dynamic>);

  Future<List<({String id, String label})>> categories() async => [
    for (final row
        in (await _api.get('categories/') as List).cast<Map<String, dynamic>>())
      (id: row['id'] as String, label: row['label'] as String),
  ];
}

final libraryProvider = Provider(
  (ref) => LibraryRepository(ref.watch(apiProvider)),
);

final categoriesProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(libraryProvider).categories(),
);

final workProvider = FutureProvider.autoDispose.family<WorkDetail, String>(
  (ref, id) => ref.watch(libraryProvider).work(id),
);

class WorkList {
  const WorkList(this.works, this.total, this.more, this.page);

  final List<Work> works;
  final int total;
  final bool more;
  final int page;
}

class WorkListController extends AsyncNotifier<WorkList> {
  WorkListController(this.query);

  final WorkQuery query;
  bool _loadingMore = false;

  @override
  Future<WorkList> build() async {
    final page = await ref.watch(libraryProvider).works(query, 1);
    return WorkList(page.works, page.total, page.more, 1);
  }

  Future<void> loadMore() async {
    final now = state.value;
    if (now == null || !now.more || _loadingMore) return;
    _loadingMore = true;
    try {
      final next = await ref.read(libraryProvider).works(query, now.page + 1);
      if (!ref.mounted) return;
      state = AsyncData(
        WorkList(
          [...now.works, ...next.works],
          next.total,
          next.more,
          now.page + 1,
        ),
      );
    } on ApiException {
      // La suite sera redemandée au prochain défilement.
    } finally {
      _loadingMore = false;
    }
  }
}

final workListProvider = AsyncNotifierProvider.autoDispose
    .family<WorkListController, WorkList, WorkQuery>(WorkListController.new);
