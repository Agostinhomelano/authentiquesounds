import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/core/api.dart';
import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/core/storage/database.dart';
import 'package:authentic_sounds/features/auth/session.dart';
import 'package:authentic_sounds/features/downloads/downloads.dart';
import 'package:authentic_sounds/features/library/models.dart';
import 'package:authentic_sounds/features/library/repository.dart';
import 'package:authentic_sounds/features/player/player.dart';
import 'package:authentic_sounds/features/player/sound.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'helpers.dart';

/// Vrai serveur sur ce poste, qui répond comme Django et sait mal se conduire.
class FileServer {
  final files = <String, List<int>>{};
  final ranges = <String?>[];
  List<Map<String, dynamic>> works = [];
  List<String> removed = [];
  int seq = 1;

  /// Coupe la connexion après ce nombre d'octets, une seule fois.
  int? cutAfter;

  /// Envoie la moitié du fichier, puis attend.
  Completer<void>? hold;
  bool corrupt = false;
  bool portal = false;
  bool ignoreRange = false;
  int? status;
  String role = 'DIRIGEANT';

  /// Range les fichiers à une autre adresse, comme en ligne.
  bool away = false;

  late final HttpServer _server;
  late final HttpServer _bucket;
  late final int _port;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _port = _server.port;
    _server.listen((request) => _answer(request).catchError((_) {}));
    _bucket = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _bucket.listen((request) => _give(request).catchError((_) {}));
  }

  Future<void> stop() async {
    await _server.close(force: true);
    await _bucket.close(force: true);
  }

  Uri here(Uri url) =>
      url.replace(scheme: 'http', host: '127.0.0.1', port: _port);

  Future<void> _answer(HttpRequest request) async {
    final path = request.uri.path.replaceFirst('/api/v1/', '');
    final response = request.response;
    Future<void> json(Object body) {
      response.write(jsonEncode(body));
      return response.close();
    }

    if (path == 'auth/refresh/') {
      return json({'access': 'a', 'refresh': 'r'});
    }
    if (path == 'auth/logout/') return json({});
    if (path == 'me/') return json(member({'role': role}));
    if (path == 'categories/') return json([]);
    if (path == 'works/changes/') {
      return json(changes(works, seq: seq, removed: removed));
    }
    final id = path.split('/')[1];
    if (!away) ranges.add(request.headers.value('range'));
    if (request.headers.value('authorization') != 'Bearer a') {
      response.statusCode = 401;
      return response.close();
    }
    if (status != null || !files.containsKey(id)) {
      response.statusCode = status ?? 404;
      return response.close();
    }
    if (away) {
      response
        ..statusCode = 302
        ..headers.set(
          'Location',
          'http://127.0.0.1:${_bucket.port}/api/v1/x/$id',
        );
      return response.close();
    }
    return _give(request);
  }

  Future<void> _give(HttpRequest request) async {
    final id = request.uri.path.replaceFirst('/api/v1/', '').split('/')[1];
    final range = request.headers.value('range');
    final response = request.response;
    if (away) {
      ranges.add(range);
      // La session ne part jamais ailleurs que chez Django.
      if (request.headers.value('authorization') != null) {
        response.statusCode = 400;
        return response.close();
      }
    }
    if (portal) {
      response.write('<html>Bienvenue sur le Wi-Fi</html>');
      return response.close();
    }
    final body = files[id]!;
    final proof = '${sha256.convert(body)}';
    response.headers.set('ETag', away ? '"autre"' : '"$proof"');
    if (away) response.headers.set('x-amz-meta-sha256', proof);
    var from = 0;
    if (range != null && !ignoreRange) {
      from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)![1]!);
      response
        ..statusCode = 206
        ..headers.set(
          'Content-Range',
          'bytes $from-${body.length - 1}/${body.length}',
        );
    }
    final rest = [...body.skip(from)];
    if (corrupt) rest[0] ^= 1;
    response
      ..contentLength = rest.length
      ..bufferOutput = false;
    if (cutAfter case final cut?) {
      cutAfter = null;
      final socket = await response.detachSocket();
      socket.add(rest.take(cut).toList());
      await socket.flush();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      socket.destroy();
      return;
    }
    if (hold case final wait?) {
      response.add(rest.take(rest.length ~/ 2).toList());
      await response.flush();
      await wait.future;
      response.add(rest.skip(rest.length ~/ 2).toList());
    } else {
      response.add(rest);
    }
    await response.close();
  }
}

class _Local extends http.BaseClient {
  _Local(this.server);

  final FileServer server;
  final _inner = IOClient();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final copy = http.Request(request.method, server.here(request.url))
      ..headers.addAll(request.headers)
      ..bodyBytes = (request as http.Request).bodyBytes;
    return _inner.send(copy);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // le vrai réseau local
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  DownloadsController.retryDelays = const [Duration(milliseconds: 100)];

  late Directory folder;
  late FileServer server;
  late FakeDevice device;
  late MemoryStore store;
  late ProviderContainer box;
  late DownloadsController downloads;
  final bytes = List.generate(200000, (i) => i * 7 % 251);

  DownloadQueue now() => box.read(downloadsProvider);
  Download item(String id) => now().of(id).single;

  Future<void> until(bool Function() ready) async {
    final clock = Stopwatch()..start();
    while (!ready()) {
      if (clock.elapsed > const Duration(seconds: 8)) {
        fail(
          'Attendu en vain : ${now().blocked} '
          '${[for (final i in now().items) (i.resource, i.status, i.received, i.problem)]}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> done(String id) =>
      until(() => now().of(id).isNotEmpty && item(id).isDone);

  Map<String, dynamic> audio(String id, {int? size}) {
    server.files[id] ??= bytes;
    final json = resource(id, 'AUDIO');
    (json['files'] as List<Object>).first as Map<String, dynamic>
      ..['size'] = size ?? server.files[id]!.length
      ..['sha256'] = '${sha256.convert(server.files[id]!)}';
    return json;
  }

  Future<void> add(List<String> ids, {int? size}) => downloads.add('w1', [
    for (final id in ids) Resource.fromJson(audio(id, size: size)),
  ]);

  /// Ouvre l'application. La base et le dossier restent d'une fois à l'autre.
  Future<void> open({Network? network = Network.wifi, FakeSound? sound}) async {
    device = FakeDevice(folder)..free = 1000000000;
    final database = AppDatabase(
      NativeDatabase(File('${folder.parent.path}/base.sqlite')),
    );
    box = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        deviceProvider.overrideWithValue(device),
        soundProvider.overrideWithValue(sound ?? FakeSound()),
        databaseProvider.overrideWithValue(database),
        secretStoreProvider.overrideWithValue(store),
        httpClientProvider.overrideWithValue(_Local(server)),
      ],
    );
    final opened = box;
    addTearDown(() async {
      opened.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await database.close();
    });
    box.listen(downloadsProvider, (_, _) {});
    downloads = box.read(downloadsProvider.notifier);
    if (network != null) device.changes.add(network);
    await until(() => box.read(sessionProvider).member != null);
  }

  setUp(() async {
    final root = Directory.systemTemp.createTempSync('downloads');
    folder = Directory('${root.path}/files')..createSync();
    addTearDown(() => root.deleteSync(recursive: true));
    server = FileServer();
    await server.start();
    addTearDown(server.stop);
    store = MemoryStore({
      'refresh_token': 'r',
      'member': jsonEncode(member()),
      'intro_seen': '1',
    });
    await open();
  });

  test('un chant arrive entier, contrôlé, et se retrouve après', () async {
    await add(['a', 'b']);
    await done('a');
    await done('b');
    expect(downloads.files('a')!.single.readAsBytesSync(), bytes);
    expect(now().used, 400000);
    expect(folder.listSync(), hasLength(2)); // plus aucun « .part »
    await add(['a']);
    expect(server.ranges, hasLength(2)); // rien n'est repris deux fois
    box.dispose();
    await open(network: Network.none);
    await done('a');
    expect(downloads.files('a'), isNotNull);
  });

  test('une partition s’efface si le membre n’est plus dirigeant', () async {
    final score = {...audio('p'), 'kind': 'SCORE'};
    server
      ..works = [
        song(resources: [audio('a'), score]),
      ]
      ..seq = 2;
    await box.read(catalogueProvider.notifier).refresh();
    await add(['a']);
    await downloads.add('w1', [Resource.fromJson(score)]);
    await done('a');
    await done('p');
    server.role = 'CHORISTE';
    await box.read(sessionProvider.notifier).refreshMember();
    await until(() => now().of('p').isEmpty);
    expect(downloads.files('a'), isNotNull);
    expect(folder.listSync(), hasLength(1));
  });

  test('une coupure reprend au même octet', () async {
    server.cutAfter = 120000;
    await add(['a']);
    await done('a');
    expect(server.ranges.first, null);
    expect(server.ranges.last, 'bytes=120000-');
    expect(downloads.files('a')!.single.readAsBytesSync(), bytes);
  });

  test('rangé en ligne : même reprise, sans y envoyer la session', () async {
    server
      ..away = true
      ..cutAfter = 80000;
    await add(['a']);
    await done('a');
    expect(server.ranges, [null, 'bytes=80000-']);
    expect(downloads.files('a')!.single.readAsBytesSync(), bytes);
  });

  test('un serveur sans reprise renvoie tout, sans mélange', () async {
    server
      ..cutAfter = 5000
      ..ignoreRange = true;
    await add(['a']);
    await done('a');
    expect(downloads.files('a')!.single.readAsBytesSync(), bytes);
  });

  test('pause, puis reprise au même endroit', () async {
    final hold = server.hold = Completer();
    await add(['a', 'b']);
    await until(() => item('a').received == 100000);
    await downloads.pause('a');
    expect(item('a').status, DownloadStatus.paused);
    await until(() => item('b').received > 0); // la file continue
    server.hold = null;
    hold.complete();
    await done('b');
    expect(item('a').status, DownloadStatus.paused);
    expect(downloads.files('a'), null);
    await downloads.resume('a');
    await done('a');
    expect(server.ranges.last, 'bytes=100000-');
    expect(downloads.files('a')!.single.readAsBytesSync(), bytes);
  });

  test('application fermée au milieu : la suite à la réouverture', () async {
    server.hold = Completer();
    await add(['a', 'b']);
    await until(() => item('a').received == 100000);
    await downloads.pause('b');
    box.dispose();
    server.hold = null;
    await open();
    await done('a');
    expect(server.ranges.last, 'bytes=100000-');
    expect(item('b').status, DownloadStatus.paused);
  });

  test('fichier abîmé : jamais disponible, puis réessayé', () async {
    server.corrupt = true;
    await add(['a']);
    await until(() => item('a').status == DownloadStatus.failed);
    expect(item('a').problem, contains('a échoué'));
    expect(downloads.files('a'), null);
    expect(folder.listSync(), isEmpty);
    server.corrupt = false;
    await downloads.resume('a');
    await done('a');
  });

  test('la page d’un Wi-Fi public n’est pas prise pour le chant', () async {
    server.portal = true;
    await add(['a']);
    await until(() => server.ranges.length >= 2);
    expect(item('a').received, 0);
    expect(folder.listSync(), isEmpty);
    server.portal = false;
    await done('a');
  });

  test('Wi-Fi uniquement : les données mobiles ne servent pas', () async {
    await downloads.setWifiOnly(true);
    final hold = server.hold = Completer();
    await add(['a']);
    await until(() => item('a').received == 100000);
    device.changes.add(Network.mobile); // le Wi-Fi est perdu en route
    await until(() => now().blocked == Blocked.wifi);
    await until(() => item('a').status == DownloadStatus.waiting);
    server.hold = null;
    hold.complete();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(server.ranges, hasLength(1));
    await downloads.setWifiOnly(false);
    await done('a');
    device.changes.add(Network.none);
    await until(() => now().blocked == Blocked.offline);
    await downloads.setWifiOnly(true);
    box.dispose();
    await open();
    await until(() => now().wifiOnly); // le réglage est gardé
  });

  test('sans place ou au-delà de la limite, rien ne démarre', () async {
    Matcher refused(String part) => throwsA(
      isA<DownloadRefused>().having(
        (e) => e.message,
        'message',
        contains(part),
      ),
    );
    await downloads.setLimit(500000);
    await add(['a', 'b']);
    await expectLater(add(['c']), refused('Limite de téléchargement atteinte'));
    expect(now().of('c'), isEmpty);
    await done('b');
    await downloads.setLimit(2000000000);
    device.free = 100100000; // 100 Mo restent toujours au téléphone
    await expectLater(add(['c']), refused('Espace insuffisant'));
    device.free = 1000000000;
    await add(['c']);
    await done('c');
  });

  test('téléchargé, puis lu sans réseau par le lecteur', () async {
    server.works = [
      song(resources: [audio('a')]),
    ];
    await box.read(catalogueProvider.notifier).refresh();
    await add(['a']);
    await done('a');
    box.dispose();
    await server.stop();
    final sound = FakeSound()..brokenScheme = 'http';
    await open(network: Network.none, sound: sound);
    final work = (await box.read(libraryProvider).work('w1'))!;
    final version = work.versions.single;
    box.listen(playerProvider, (_, _) {});
    await box
        .read(playerProvider.notifier)
        .open(work, version, version.find('AUDIO', 'FULL')!);
    expect(sound.loaded.single.$1, endsWith('/a-1'));
    expect(box.read(playerProvider)!.failed, isFalse);
  });

  test(
    'sans compte : refusé, et les fichiers attendent la reconnexion',
    () async {
      await add(['a']);
      await done('a');
      await box.read(sessionProvider.notifier).logout();
      expect(downloads.files('a'), null);
      expect(folder.listSync(), hasLength(1));
      await until(() => now().blocked == Blocked.account);
      await expectLater(add(['b']), throwsA(isA<DownloadRefused>()));
    },
  );

  test('chant retiré par un administrateur : effacé du téléphone', () async {
    server
      ..works = [
        song(resources: [audio('a')]),
      ]
      ..seq = 2;
    await box.read(catalogueProvider.notifier).refresh();
    await add(['a']);
    await done('a');
    await box.read(catalogueProvider.notifier).refresh();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(item('a').isDone, isTrue); // toujours publié
    server
      ..works = []
      ..removed = ['w1']
      ..seq = 3;
    await box.read(catalogueProvider.notifier).refresh();
    await until(() => now().items.isEmpty);
    expect(folder.listSync(), isEmpty);
  });

  test('retirer pendant l’arrivée ne laisse rien derrière', () async {
    final hold = server.hold = Completer();
    await add(['a']);
    await until(() => item('a').received == 100000);
    await downloads.remove('a');
    hold.complete();
    await until(() => folder.listSync().isEmpty);
    server.hold = null;
    await add(['a']);
    await done('a');
    expect(downloads.files('a')!.single.readAsBytesSync(), bytes);
    await downloads.removeAll();
    expect(folder.listSync(), isEmpty);
    expect(now().used, 0);
  });

  test('fichier disparu du serveur : on le dit, et la file continue', () async {
    await add(['a']);
    await done('a');
    server.files.remove('b');
    final gone = Resource.fromJson(audio('b'));
    server.files.remove('b');
    await downloads.add('w1', [gone]);
    await until(() => item('b').status == DownloadStatus.failed);
    expect(item('b').problem, contains('n’est plus disponible'));
    await add(['c']);
    await done('c');
  });

  test('tailles lisibles', () {
    expect(formatSize(4800000), '4,8 Mo');
    expect(formatSize(684000000), '684 Mo');
    expect(formatSize(2000000000), '2 Go');
    expect(formatSize(20000), 'moins de 0,1 Mo');
    expect(formatSize(0), '0 Mo');
  });
}
