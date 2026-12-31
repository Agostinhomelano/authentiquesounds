import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/fetch.dart';
import '../../core/storage/shelf.dart';

/// Une version publiée sur le serveur.
class Release {
  Release(Map<String, dynamic> json)
    : version = json['version'] as String,
      build = json['build'] as int,
      size = json['size'] as int,
      sha256 = json['sha256'] as String,
      notes = json['notes'] as String,
      url = json['url'] as String;

  final String version;
  final int build;
  final int size;
  final String sha256;
  final String notes;
  final String url;
}

class AppUpdate {
  const AppUpdate({
    this.installed,
    this.release,
    this.received = 0,
    this.running = false,
    this.problem,
  });

  /// La version de ce téléphone.
  final String? installed;

  /// Une version plus récente, ou rien.
  final Release? release;
  final int received;
  final bool running;
  final String? problem;

  /// Entière sur le téléphone : il ne reste qu'à l'installer.
  bool get arrived => release != null && received == release!.size;

  AppUpdate _with({int? received, bool? running, String? problem}) => AppUpdate(
    installed: installed,
    release: release,
    received: received ?? this.received,
    running: running ?? this.running,
    problem: problem,
  );
}

/// Cherche une nouvelle version à l'ouverture et à chaque retour dans
/// l'application. Rien ne se télécharge sans l'accord de l'usager.
class UpdateController extends Notifier<AppUpdate> {
  FetchJob? _job;

  @override
  AppUpdate build() {
    if (!ref.watch(deviceProvider).canStore) return const AppUpdate();
    final lifecycle = AppLifecycleListener(onResume: _quietly);
    ref.onDispose(() {
      lifecycle.dispose();
      _job?.stop();
    });
    Future.microtask(_quietly);
    return const AppUpdate();
  }

  Future<void> _quietly() async {
    try {
      await check();
    } on Exception {
      // Sans réseau, on verra la prochaine fois.
    }
  }

  /// Demande au serveur. Sans réponse, lève une [ApiException].
  Future<void> check() async {
    if (_job != null || !ref.mounted) return;
    final device = ref.read(deviceProvider);
    final api = ref.read(apiProvider);
    final mine = await device.version();
    if (!ref.mounted) return;
    if (state.installed == null) state = AppUpdate(installed: mine.name);
    Release? found;
    try {
      found = Release(
        await api.getPublic('app/latest/') as Map<String, dynamic>,
      );
    } on ApiException catch (error) {
      if (error.status != 404) rethrow; // 404 : rien n'est encore publié
    }
    if (found != null && found.build <= mine.build) found = null;
    final folder = await device.updates();
    // Une version installée ou dépassée ne sert plus.
    for (final file in folder.listSync().whereType<File>()) {
      if (found == null || file.uri.pathSegments.last != _name(found)) {
        file.deleteSync();
      }
    }
    final part = found == null ? null : _file(folder, found);
    if (!ref.mounted || _job != null) return;
    state = AppUpdate(
      installed: mine.name,
      release: found,
      received: part != null && part.existsSync() ? part.lengthSync() : 0,
      problem: found?.build == state.release?.build ? state.problem : null,
    );
  }

  static String _name(Release release) =>
      'authentic-sounds-${release.build}.apk';

  static File _file(Directory folder, Release release) =>
      File('${folder.path}/${_name(release)}');

  /// Télécharge ce qui manque, contrôle le fichier, puis ouvre l'installateur.
  Future<void> install() async {
    final release = state.release;
    if (release == null || _job != null) return;
    final job = _job = FetchJob();
    final device = ref.read(deviceProvider);
    state = state._with(running: true);
    String? problem;
    try {
      final part = _file(await device.updates(), release);
      final result = await fetchFile(
        ref.read(apiProvider),
        url: release.url,
        size: release.size,
        sha256: release.sha256,
        part: FileArriving(part),
        // L'installation a besoin de place, elle aussi.
        room: () async => await device.freeSpace() - 2 * release.size,
        job: job,
        onProgress: (received) {
          if (ref.mounted) {
            state = state._with(received: received, running: true);
          }
        },
      );
      problem = result.problem;
      if (problem != null && ref.mounted && !part.existsSync()) {
        state = state._with(received: 0, running: true); // fichier abîmé
      }
      if (result.done && ref.mounted) {
        state = state._with(received: release.size, running: true);
        await device.install(part.path);
      }
    } on PlatformException {
      problem = 'L’installation n’a pas pu démarrer. Réessaie.';
    } on FileSystemException {
      problem = 'La mise à jour a échoué. Réessaie.';
    } on Exception catch (error) {
      if (error is! ApiException &&
          error is! http.ClientException &&
          error is! TimeoutException &&
          error is! IOException) {
        rethrow;
      }
      if (!job.stopped) {
        problem = 'Connexion interrompue. Réessaie pour continuer.';
      }
    } finally {
      _job = null;
      if (ref.mounted) state = state._with(running: false, problem: problem);
    }
  }

  void stop() => _job?.stop();
}

final updateProvider = NotifierProvider<UpdateController, AppUpdate>(
  UpdateController.new,
);
