import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/fetch.dart';
import '../../core/storage/database.dart';
import '../auth/session.dart';
import '../library/models.dart';
import '../library/repository.dart';

enum DownloadStatus { waiting, running, paused, failed, done }

/// Pourquoi toute la file attend. Rien à faire pour l'usager : elle repart seule.
enum Blocked {
  account('Connecte-toi pour reprendre'),
  offline('En attente de connexion'),
  wifi('En attente du Wi-Fi');

  const Blocked(this.label);

  final String label;
}

/// Un fichier de la file. Une partition en photos en a un par page.
@immutable
class Download {
  const Download(this.row, this.status, {this.received = 0, this.problem});

  final DownloadRow row;
  final DownloadStatus status;
  final int received;

  /// Ce qui a empêché le téléchargement, à montrer avec « Réessayer ».
  final String? problem;

  String get resource => row.resource;
  String get work => row.work;
  int get size => row.size;
  String get _name => '${row.resource}-${row.page}';
  bool get isDone => status == DownloadStatus.done;

  Download _with(DownloadStatus status, {int? received, String? problem}) =>
      Download(
        row,
        status,
        received: received ?? this.received,
        problem: problem,
      );
}

@immutable
class DownloadQueue {
  const DownloadQueue({
    this.items = const [],
    this.blocked,
    this.wifiOnly = false,
    this.limit = 2000000000,
  });

  /// Dans l'ordre de la file.
  final List<Download> items;
  final Blocked? blocked;
  final bool wifiOnly;

  /// Octets que les chants gardés peuvent occuper en tout.
  final int limit;

  int get used => items.fold(0, (sum, item) => sum + item.received);
  int get _reserved => items.fold(0, (sum, item) => sum + item.size);

  Iterable<Download> of(String resource) =>
      items.where((item) => item.resource == resource);

  DownloadQueue _with({
    List<Download>? items,
    Blocked? Function()? blocked,
    bool? wifiOnly,
    int? limit,
  }) => DownloadQueue(
    items: items ?? this.items,
    blocked: blocked == null ? this.blocked : blocked(),
    wifiOnly: wifiOnly ?? this.wifiOnly,
    limit: limit ?? this.limit,
  );
}

/// Le téléchargement ne démarre pas, et voici pourquoi.
class DownloadRefused implements Exception {
  const DownloadRefused(this.message);

  final String message;

  @override
  String toString() => message;
}

/// « 4,8 Mo », ou « 1,2 Go » au-delà de mille.
String formatSize(int bytes) {
  final (value, unit) = bytes < 1000000000
      ? (bytes / 1000000, 'Mo')
      : (bytes / 1000000000, 'Go');
  if (value > 0 && value < .1) return 'moins de 0,1 $unit';
  final text = value.toStringAsFixed(value >= 100 ? 0 : 1);
  return '${text.replaceFirst('.', ',').replaceFirst(',0', '')} $unit';
}

/// File de téléchargement : un fichier à la fois, dans l'ordre demandé.
///
/// Un fichier arrive en « .part ». Coupé, il reprend là où il en était. Il ne
/// prend son nom définitif qu'après le contrôle de son empreinte.
class DownloadsController extends Notifier<DownloadQueue> {
  /// Place toujours laissée au téléphone.
  static const _spare = 100000000;

  /// Attente avant de rappeler un serveur qui ne répond pas.
  @visibleForTesting
  static var retryDelays = const [
    Duration(seconds: 5),
    Duration(seconds: 20),
    Duration(minutes: 1),
  ];

  late Future<void> _loaded;
  Directory? _folder;
  Network? _network;
  Timer? _retry;
  int _failures = 0;
  bool _working = false;
  _Job? _job;

  AppDatabase get _db => ref.read(databaseProvider);

  @override
  DownloadQueue build() {
    ref
      ..watch(deviceProvider)
      ..listen(networkProvider, (_, network) {
        _network = network.value;
        _retryNow();
      });
    _network = ref.read(networkProvider).value;
    final lifecycle = AppLifecycleListener(onResume: _retryNow);
    ref
      ..listen(sessionProvider.select((s) => s.member != null), (_, _) => _go())
      ..listen(
        sessionProvider.select((s) => s.member?.canPublish),
        (_, _) => _dropWithdrawn(checked: false),
      )
      ..listen(catalogueCheckedProvider, (_, _) => _dropWithdrawn())
      ..onDispose(() {
        lifecycle.dispose();
        _retry?.cancel();
        _job?.stop();
      });
    _loaded = Future(_load);
    return const DownloadQueue();
  }

  // ——— Ce que les écrans demandent ———

  /// Met des ressources dans la file, ou relance celles qui y sont déjà.
  Future<void> add(String work, Iterable<Resource> resources) async {
    if (!ref.read(deviceProvider).canStore) {
      throw const DownloadRefused(
        'Télécharge les chants depuis l’application Android.',
      );
    }
    if (ref.read(sessionProvider).member == null) {
      throw const DownloadRefused('Connecte-toi pour télécharger.');
    }
    await _loaded;
    final free = await ref.read(deviceProvider).freeSpace();
    // À partir d'ici, rien n'attend avant que la place soit réservée.
    final known = {for (final item in state.items) item._name};
    final wanted = [
      for (final resource in resources)
        for (final file in resource.files)
          DownloadRow(
            resource: resource.id,
            page: file.page,
            work: work,
            url: '${file.url}download/',
            size: file.size,
            sha256: file.sha256,
            status: DownloadStatus.waiting.name,
          ),
    ].map((row) => Download(row, DownloadStatus.waiting)).toList();
    final fresh = wanted.where((item) => !known.contains(item._name)).toList();
    final size = fresh.fold(0, (sum, item) => sum + item.size);
    final room = state.limit - state._reserved;
    if (size > room) {
      throw DownloadRefused(
        'Limite de téléchargement atteinte. Libère de l’espace ou augmente-la dans les paramètres.',
      );
    }
    final missing = state._reserved - state.used;
    if (size > 0 && size + missing + _spare > free) {
      throw DownloadRefused(
        'Espace insuffisant : ${formatSize(size)} nécessaires.',
      );
    }
    state = state._with(items: [...state.items, ...fresh]);
    await _db.batch(
      (batch) => batch.insertAll(_db.downloads, [
        for (final item in fresh) item.row,
      ], mode: InsertMode.insertOrIgnore),
    );
    for (final id in {for (final item in wanted) item.resource}) {
      await resume(id);
    }
  }

  Future<void> pause(String resource) => _change(
    resource,
    (item) => item.isDone || item.status == DownloadStatus.failed
        ? null
        : DownloadStatus.paused,
  );

  /// Reprend après une pause, ou réessaie après un problème.
  Future<void> resume(String resource) => _change(
    resource,
    (item) =>
        item.status == DownloadStatus.paused ||
            item.status == DownloadStatus.failed
        ? DownloadStatus.waiting
        : null,
  );

  Future<void> _change(
    String resource,
    DownloadStatus? Function(Download item) choose,
  ) async {
    await _loaded;
    for (final item in state.of(resource).toList()) {
      if (choose(item) case final status?) {
        if (_job?.name == item._name) _job!.stop();
        await _set(item._with(status));
      }
    }
    _retryNow();
  }

  /// Retire de la file et efface du téléphone.
  Future<void> remove(String resource) async {
    await _loaded;
    await _remove(state.of(resource).toList());
  }

  Future<void> removeAll() async {
    await _loaded;
    await _remove(state.items);
  }

  Future<void> setWifiOnly(bool value) async {
    await _loaded;
    state = state._with(wifiOnly: value);
    _go();
    await _save('wifi_only', value ? 1 : 0);
  }

  /// Baisser la limite n'efface rien : elle compte pour les prochains ajouts.
  Future<void> setLimit(int bytes) async {
    await _loaded;
    state = state._with(limit: bytes);
    await _save('limit', bytes);
  }

  /// Fichiers prêts d'une ressource, dans l'ordre des pages. Rien sans compte :
  /// ils restent sur le téléphone et reviennent à la prochaine connexion.
  List<File>? files(String resource) {
    final items = state.of(resource).toList()
      ..sort((a, b) => a.row.page.compareTo(b.row.page));
    if (items.isEmpty ||
        !items.every((item) => item.isDone) ||
        ref.read(sessionProvider).member == null) {
      return null;
    }
    final files = [for (final item in items) _file(item)];
    return files.every((file) => file.existsSync()) ? files : null;
  }

  /// Fichiers gardés sur ce téléphone, ou rien : il faut alors Internet.
  Future<List<File>?> kept(String resource) async {
    try {
      await _loaded;
      return ref.mounted ? files(resource) : null;
    } on Exception {
      return null; // Mémoire illisible : la lecture en ligne reste possible.
    }
  }

  // ——— Mémoire ———

  File _file(Download item) => File('${_folder!.path}/${item._name}');
  File _part(Download item) => File('${_file(item).path}.part');

  Future<void> _load() async {
    if (!ref.mounted || !ref.read(deviceProvider).canStore) return;
    final settings = {
      for (final row in await _db.select(_db.settings).get())
        row.name: row.value,
    };
    final rows = await (_db.select(
      _db.downloads,
    )..orderBy([(row) => OrderingTerm.asc(row.rowId)])).get();
    if (!ref.mounted) return;
    _folder = await ref.read(deviceProvider).folder();
    final items = <Download>[];
    for (final row in rows) {
      var item = Download(
        row,
        DownloadStatus.values.byName(row.status),
        problem: row.problem,
      );
      // Le téléphone fait foi : un fichier peut manquer, ou être arrivé juste
      // avant la fermeture de l'application.
      final file = _file(item);
      final whole = file.existsSync() && file.lengthSync() == row.size;
      final part = _part(item);
      item = whole
          ? item._with(DownloadStatus.done, received: row.size)
          : item._with(
              item.isDone ? DownloadStatus.waiting : item.status,
              received: part.existsSync() ? part.lengthSync() : 0,
              problem: item.problem,
            );
      items.add(item);
    }
    // Restes d'un retrait interrompu.
    final names = {for (final item in items) item._name};
    for (final entry in _folder!.listSync().whereType<File>()) {
      final name = entry.uri.pathSegments.last.replaceFirst('.part', '');
      if (!names.contains(name)) _delete(entry);
    }
    if (!ref.mounted) return;
    state = state._with(
      items: items,
      wifiOnly: settings['wifi_only'] == 1,
      limit: settings['limit'],
    );
    _go();
  }

  Future<void> _save(String name, int value) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(SettingRow(name: name, value: value));

  /// Change une ligne à l'écran, et en mémoire si son statut change.
  Future<void> _set(Download next) async {
    final before = _find(next._name);
    if (before == null) return; // retirée entre-temps
    state = state._with(
      items: [
        for (final item in state.items) item._name == next._name ? next : item,
      ],
    );
    // « En cours » n'est jamais gardé : à la réouverture, le fichier attend.
    final kept = next.status == DownloadStatus.running
        ? DownloadStatus.waiting
        : next.status;
    if (before.status == next.status && before.problem == next.problem) return;
    await (_db.update(_db.downloads)..where(
          (row) =>
              row.resource.equals(next.resource) &
              row.page.equals(next.row.page),
        ))
        .write(
          DownloadsCompanion(
            status: Value(kept.name),
            problem: Value(next.problem),
          ),
        );
  }

  Download? _find(String name) =>
      state.items.where((item) => item._name == name).firstOrNull;

  Future<void> _remove(List<Download> gone) async {
    final names = {for (final item in gone) item._name};
    state = state._with(
      items: [
        for (final item in state.items)
          if (!names.contains(item._name)) item,
      ],
    );
    for (final item in gone) {
      _delete(_file(item));
      // Le travail en cours efface lui-même son fichier, une fois refermé.
      _job?.name == item._name ? _job!.stop() : _delete(_part(item));
    }
    // En une fois : un rajout immédiat passera forcément après.
    await _db.batch((batch) {
      for (final item in gone) {
        batch.deleteWhere(
          _db.downloads,
          (row) =>
              row.resource.equals(item.resource) &
              row.page.equals(item.row.page),
        );
      }
    });
    _go();
  }

  static void _delete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      // Encore ouvert : effacé à la prochaine ouverture de l'application.
    }
  }

  /// Un chant retiré par un administrateur quitte aussi ce téléphone, comme les
  /// partitions d'un membre qui n'est pas dirigeant. Sans
  /// relire les chants (`checked` faux), un chant absent n'est pas forcément
  /// retiré : seules les partitions partent.
  Future<void> _dropWithdrawn({bool checked = true}) async {
    await _loaded;
    if (!ref.mounted || state.items.isEmpty) return;
    final works = {for (final item in state.items) item.work};
    final songs = await (_db.select(
      _db.songs,
    )..where((row) => row.id.isIn(works))).get();
    if (!ref.mounted) return;
    // Sans compte, rien ne s'efface : la personne va peut-être revenir.
    final closed =
        ref.read(sessionProvider).member != null &&
        !ref.read(seesScoresProvider);
    final published = <(String, int, String)>{};
    final scores = <String>{};
    for (final song in songs) {
      final work = WorkDetail.fromJson(
        jsonDecode(song.sheet) as Map<String, dynamic>,
      );
      for (final resource in work.versions.expand((v) => v.resources)) {
        if (resource.kind == 'SCORE') scores.add(resource.id);
        for (final file in resource.files) {
          published.add((resource.id, file.page, file.sha256));
        }
      }
    }
    final gone = [
      for (final item in state.items)
        if (closed && scores.contains(item.resource) ||
            checked &&
                !published.contains((
                  item.resource,
                  item.row.page,
                  item.row.sha256,
                )))
          item,
    ];
    if (gone.isNotEmpty) await _remove(gone);
  }

  // ——— La file ———

  Blocked? get _blocked {
    if (ref.read(sessionProvider).member == null) return Blocked.account;
    if (_network == null || _network == Network.none) return Blocked.offline;
    if (state.wifiOnly && _network != Network.wifi) return Blocked.wifi;
    return _retry == null ? null : Blocked.offline;
  }

  void _retryNow() {
    _retry?.cancel();
    _retry = null;
    _failures = 0;
    _go();
  }

  void _retryLater() {
    if (!ref.mounted) return;
    final last = retryDelays.length - 1;
    _retry?.cancel();
    _retry = Timer(retryDelays[_failures < last ? _failures : last], () {
      _retry = null;
      _go();
    });
    _failures++;
  }

  Future<void> _go() async {
    if (!ref.mounted) return;
    final blocked = _blocked;
    if (state.blocked != blocked) {
      state = state._with(blocked: () => blocked);
    }
    if (blocked != null) _job?.stop();
    if (_working || _folder == null) return;
    _working = true;
    try {
      while (ref.mounted) {
        final blocked = _blocked;
        if (state.blocked != blocked) {
          state = state._with(blocked: () => blocked);
        }
        final next = state.items
            .where((item) => item.status == DownloadStatus.waiting)
            .firstOrNull;
        if (blocked != null || next == null) break;
        await _fetch(next);
      }
    } finally {
      _working = false;
    }
  }

  Future<void> _fetch(Download item) async {
    final job = _job = _Job(item._name);
    try {
      await _set(item._with(DownloadStatus.running));
      final problem = await _receive(item, job);
      if (!ref.mounted) return;
      if (problem == null) {
        _failures = 0;
      } else {
        await _finish(job, DownloadStatus.failed, problem: problem);
      }
    } on FileSystemException {
      final free = ref.mounted ? await ref.read(deviceProvider).freeSpace() : 0;
      if (!ref.mounted) return;
      await _finish(
        job,
        DownloadStatus.failed,
        problem: free < _spare
            ? 'Espace insuffisant sur le téléphone'
            : 'Le téléchargement a échoué. Réessaie.',
      );
    } on Exception catch (error) {
      // Coupure, serveur muet ou session à renouveler : on garde ce qui est là.
      if (error is! ApiException &&
          error is! http.ClientException &&
          error is! TimeoutException &&
          error is! IOException) {
        rethrow;
      }
      if (!job.stopped) _retryLater();
    } finally {
      if (ref.mounted) {
        final now = _find(job.name);
        if (now == null) {
          _delete(_part(item));
          _delete(_file(item));
        } else if (now.status == DownloadStatus.running) {
          await _set(now._with(DownloadStatus.waiting));
        }
      }
      _job = null;
    }
  }

  /// Change le statut, sauf si l'usager a mis en pause ou retiré entre-temps.
  Future<void> _finish(
    _Job job,
    DownloadStatus status, {
    String? problem,
  }) async {
    final now = _find(job.name);
    if (now == null || now.status != DownloadStatus.running) return;
    await _set(
      now._with(
        status,
        problem: problem,
        received: status == DownloadStatus.done
            ? now.size
            : _part(now).existsSync()
            ? _part(now).lengthSync()
            : 0,
      ),
    );
  }

  /// Rend le problème à montrer, ou rien si le fichier est prêt ou à reprendre.
  Future<String?> _receive(Download item, _Job job) async {
    final DownloadRow(:size, :sha256, :url) = item.row;
    final part = _part(item);
    final device = ref.read(deviceProvider);
    // Déjà ouverte à l'écran : inutile de la demander une seconde fois.
    final viewed = viewedFile(sha256);
    if (!part.existsSync() &&
        viewed.existsSync() &&
        viewed.lengthSync() == size) {
      await viewed.copy(part.path);
    }
    final (:done, :problem) = await fetchFile(
      ref.read(apiProvider),
      url: url,
      size: size,
      sha256: sha256,
      part: part,
      room: () async => await device.freeSpace() - _spare,
      job: job,
      onData: () => _failures = 0,
      onProgress: (received) => _progress(job, received),
    );
    if (!done || !ref.mounted) return problem;
    if (_find(job.name) == null) return null;
    await part.rename(_file(item).path);
    final now = _find(job.name);
    // Mis en pause pendant le contrôle : il est complet, autant le garder.
    if (now != null) {
      await _set(now._with(DownloadStatus.done, received: size));
    }
    return null;
  }

  void _progress(_Job job, int received) {
    if (!ref.mounted) return;
    final now = _find(job.name);
    if (now == null || now.received == received) return;
    state = state._with(
      items: [
        for (final item in state.items)
          item._name == job.name
              ? now._with(now.status, received: received, problem: now.problem)
              : item,
      ],
    );
  }
}

class _Job extends FetchJob {
  _Job(this.name);

  final String name;
}

final downloadsProvider = NotifierProvider<DownloadsController, DownloadQueue>(
  DownloadsController.new,
);

/// Où le lecteur trouve un audio gardé. À part, pour l'essayer seul.
final keptAudioProvider = Provider<Future<Uri?> Function(String resource)>(
  (ref) =>
      (resource) async =>
          (await ref.read(keptFilesProvider)(resource))?.first.uri,
);

/// Tous les fichiers gardés d'une ressource, dans l'ordre des pages.
final keptFilesProvider =
    Provider<Future<List<File>?> Function(String resource)>(
      (ref) =>
          (resource) => ref.read(downloadsProvider.notifier).kept(resource),
    );
