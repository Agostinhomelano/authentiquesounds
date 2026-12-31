import 'dart:ui' as ui;
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/app.dart';
import 'package:authentic_sounds/core/api.dart';
import 'package:authentic_sounds/core/audio_cut.dart';
import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/core/storage/database.dart';
import 'package:authentic_sounds/features/auth/intro_pages.dart';
import 'package:authentic_sounds/features/downloads/downloads.dart';
import 'package:authentic_sounds/features/player/sound.dart';
import 'package:authentic_sounds/features/library/covers.dart';
import 'package:authentic_sounds/features/library/models.dart';
import 'package:drift/drift.dart' show QueryExecutor, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/services.dart';

class MemoryStore extends SecretStore {
  MemoryStore([Map<String, String>? values]) : values = {...?values};

  final Map<String, String> values;

  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Faux son : garde les ordres reçus et répond comme le module audio.
class FakeSound extends Sound {
  final loaded = <(String, Duration)>[];

  /// Une adresse qui ne se charge pas, par exemple « file ».
  String? brokenScheme;
  final _states = StreamController<SoundState>.broadcast();
  final _errors = StreamController<void>.broadcast(sync: true);
  final _positions = StreamController<Duration>.broadcast(sync: true);

  /// Retient les chargements jusqu'à ce que le test les libère.
  final waiting = <Completer<void>>[];
  bool slow = false;
  bool broken = false;
  bool playing = false;
  bool _ended = false;
  @override
  Duration position = Duration.zero;

  @override
  Stream<SoundState> get states => _states.stream;
  @override
  Stream<void> get errors => _errors.stream;
  @override
  Stream<Duration?> get durations => const Stream.empty();
  @override
  Stream<Duration> get positions => _positions.stream;

  void _say({bool finished = false}) =>
      _states.add((playing: playing, loading: false, finished: finished));

  void advanceTo(Duration time) => _positions.add(position = time);
  void finish() {
    _ended = true;
    _say(finished: true);
  }

  void cut() => _errors.add(null);

  @override
  Future<void> load(Uri address, Duration start) async {
    loaded.add((address.path, start));
    if (slow) {
      final turn = Completer<void>();
      waiting.add(turn);
      await turn.future;
    }
    if (broken || address.scheme == brokenScheme) {
      cut(); // le vrai module prévient aussi par ce chemin
      throw Exception('illisible');
    }
    position = start;
    _ended = false;
  }

  @override
  Future<void> play() async {
    playing = true;
    if (_ended) _say(finished: true); // le vrai module a ce retard
    _ended = false;
    _say();
  }

  @override
  Future<void> pause() async {
    playing = false;
    _say(finished: _ended);
  }

  @override
  Future<void> stop() async => playing = false;
  @override
  Future<void> seek(Duration position) async => advanceTo(position);
  @override
  Future<void> dispose() async {}
}

/// Faux outil de coupe : retient les passages gardés, écrit un petit fichier.
class FakeTools extends AudioTools {
  FakeTools({this.video = false});

  final bool video;
  final cuts = <List<Span>>[];

  @override
  Future<AudioInfo> read(String path) async => (
    length: const Duration(minutes: 4),
    extension: video ? 'm4a' : 'mp3',
    video: video,
  );

  @override
  Future<AudioInfo> cut(String path, String to, List<Span> keep) async {
    cuts.add(keep);
    File(to).writeAsBytesSync(utf8.encode('coupe ${cuts.length}'));
    return read(path);
  }
}

/// Image PNG d'un point.
final onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// Page blanche haute de 2 pour une largeur de 1.
final tallPage = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAAAAAC86un7AAAADElEQVR4nGN4x/AOAAO8Ad3bw44dAAAAAElFTkSuQmCC',
);

class FakeDevice extends Device {
  FakeDevice([this.directory]);

  final Directory? directory;
  final changes = StreamController<Network>();
  int free = 1000000000;

  @override
  bool get canStore => directory != null;
  @override
  Stream<Network> get network => changes.stream;
  @override
  Future<int> freeSpace() async => free;
  @override
  Future<Directory> folder() async => directory!;
  @override
  Future<Directory> waiting(String member) async =>
      Directory('${directory!.path}/waiting/$member')
        ..createSync(recursive: true);
  @override
  Future<int> pdfPages(String path) async => 3;
  @override
  Future<Uint8List> pdfPicture(String path, int page, int width) async {
    drawn.add(page);
    return tallPage;
  }

  @override
  Future<({String name, int build})> version() async =>
      (name: '0.2.0', build: 2);
  @override
  Future<Directory> updates() async =>
      Directory('${directory!.path}/updates').create();
  @override
  Future<void> install(String path) async => installs.add(path);

  @override
  Future<bool> save(String path, String name, String mime) async {
    saved.add('$name $mime');
    return true;
  }

  @override
  Future<List<PickedFile>> pick(List<String> mimes, {bool many = false}) async {
    picks.add('${mimes.join(' ')} $many');
    return chosen;
  }

  @override
  Future<List<PhoneAudio>?> audios({bool ask = true}) async {
    if (ask && grants) allowed = true;
    return allowed ? phone : null;
  }

  @override
  Future<PickedFile> copyAudio(PhoneAudio audio) async =>
      chosen.singleWhere((file) => file.name == audio.name);
  @override
  Future<void> openSettings() async {}

  @override
  Future<void> remind(List<Reminder> reminders) async =>
      this.reminders = reminders;
  @override
  Future<void> allowReminders() async => asked++;
  @override
  Future<String?> openedReminder() async {
    final route = touched;
    touched = null;
    return route;
  }

  @override
  void onReminder(void Function() opened) => onTouch = opened;

  /// Les rappels programmés, et celui qu'on touche.
  List<Reminder>? reminders;
  var asked = 0;
  String? touched;
  void Function()? onTouch;

  /// Les audios du téléphone, et l'accord de la personne.
  List<PhoneAudio> phone = const [];
  var allowed = true;
  var grants = true;

  /// Ce que la personne choisit dans ses fichiers.
  List<PickedFile> chosen = const [];
  final picks = <String>[];

  /// Fichiers copiés dans les Téléchargements.
  final saved = <String>[];

  /// Fichiers donnés à l'installateur.
  final installs = <String>[];

  /// Pages demandées au téléphone.
  final drawn = <int>[];
}

/// Fausse file : montre l'état voulu et retient les ordres reçus.
class FakeDownloads extends DownloadsController {
  FakeDownloads(this.first);

  final DownloadQueue first;
  final orders = <String>[];
  String? refusal;

  void show(DownloadQueue queue) => state = queue;

  @override
  DownloadQueue build() => first;
  @override
  Future<void> add(String work, Iterable<Resource> resources) async {
    if (refusal case final message?) throw DownloadRefused(message);
    orders.add('add ${resources.map((r) => r.id).join(',')}');
  }

  @override
  Future<void> pause(String resource) async => orders.add('pause $resource');
  @override
  Future<void> resume(String resource) async => orders.add('resume $resource');
  @override
  Future<void> remove(String resource) async => orders.add('remove $resource');
  @override
  Future<void> removeAll() async => orders.add('removeAll');
  @override
  Future<void> setWifiOnly(bool value) async => show(
    DownloadQueue(items: state.items, wifiOnly: value, limit: state.limit),
  );
  @override
  Future<void> setLimit(int bytes) async => show(
    DownloadQueue(items: state.items, wifiOnly: state.wifiOnly, limit: bytes),
  );
}

Download download(
  String resource,
  DownloadStatus status, {
  String work = 'w1',
  int size = 4800000,
  int? received,
  String? problem,
}) => Download(
  DownloadRow(
    resource: resource,
    page: 1,
    work: work,
    url: '',
    size: size,
    sha256: 'x',
    status: status.name,
  ),
  status,
  received: received ?? (status == DownloadStatus.done ? size : 0),
  problem: problem,
);

typedef Reply = (int status, Object? body);

/// Faux serveur : une fonction par « MÉTHODE chemin », et la liste des appels reçus.
class FakeServer {
  FakeServer(this.routes);

  final Map<String, Reply Function(http.Request)> routes;
  final calls = <http.Request>[];
  bool offline = false;

  late final client = MockClient((request) async {
    calls.add(request);
    if (offline) throw http.ClientException('réseau coupé');
    final path = request.url.path.replaceFirst('/api/v1/', '');
    final route = routes['${request.method} $path'];
    final (status, body) =
        route?.call(request) ?? (404, {'detail': 'Introuvable : $path'});
    if (body is Uint8List) return http.Response.bytes(body, status);
    return http.Response.bytes(
      body == null ? [] : utf8.encode(jsonEncode(body)),
      status,
    );
  });

  List<String> get paths => [
    for (final call in calls)
      '${call.method} ${call.url.path.replaceFirst('/api/v1/', '')}',
  ];
}

Map<String, dynamic> member([Map<String, dynamic> extra = const {}]) => {
  'id': 'u1',
  'email': 'esther@exemple.cd',
  'phone': '+243820555027',
  'nom': 'Kabongo',
  'postnom': '',
  'prenom': 'Esther',
  'sex': 'F',
  'role': 'CHORISTE',
  'community': {
    'id': 'c1',
    'name': 'Cité Verte',
    'flock': null,
    'district': 'Mont Ngafula',
    'field': 'Kinshasa',
  },
  'ministry': null,
  ...extra,
};

Map<String, dynamic> resource(
  String id,
  String kind, {
  String? voice,
  String text = '',
  String? sync,
  Map<String, dynamic> cues = const {},
  String translation = '',
}) => {
  'id': id,
  'version': 'v1',
  'kind': kind,
  'scope': voice == null ? 'FULL' : 'PART',
  'voice': voice,
  'voice_label': const {
    'S': 'Soprano',
    'S1': 'Soprano 1',
    'S2': 'Soprano 2',
    'A': 'Alto',
    'B': 'Basse',
  }[voice],
  'voice_family': voice?.substring(0, 1),
  'voice_position': voice == null
      ? null
      : (' SATB'.indexOf(voice[0])) * 10 +
            (int.tryParse(voice.substring(1)) ?? 0),
  'text': text,
  'language': text.isEmpty ? '' : 'Français',
  'translation': translation,
  'translation_language': translation.isEmpty ? '' : 'Français',
  'sync_group_id': sync,
  'cues': cues,
  'published_at': '2026-12-28T10:00:00Z',
  'files': text.isNotEmpty
      ? <Object>[]
      : [
          {
            'page_no': 1,
            'size': 1000,
            'sha256': 'x',
            'url': '/api/v1/resources/$id/files/1/',
            'duration_ms': kind == 'AUDIO' ? 252000 : null,
            'page_count': kind == 'SCORE' ? 3 : null,
          },
        ],
  'contributor': {
    'name': 'Jean Mukendi',
    'ministry': 'Prêtre',
    'community': 'Cité Verte',
    'district': 'Mont Ngafula',
  },
};

Map<String, dynamic> song({
  String id = 'w1',
  String title = 'Grâce infinie',
  List<Map<String, dynamic>>? resources,
}) => {
  'id': id,
  'title': title,
  'author': 'Mélodie traditionnelle',
  'composer': '',
  'category': 'Cantiques',
  'audio': ['A'],
  'score': <String>[],
  'has_lyrics': true,
  'description': '',
  'aliases': <String>[],
  'versions': [
    {
      'id': 'v1',
      'label': 'Arrangement original',
      'key_signature': '',
      'arranger': '',
      'resources':
          resources ??
          [
            resource('r1', 'AUDIO', voice: 'A'),
            resource(
              'r2',
              'LYRICS',
              text:
                  'Ta grâce m’a trouvé\net je chante\n\n'
                  'Refrain\nGrâce infinie\n\nTa lumière me guide',
            ),
          ],
    },
  ],
};

/// Réponse de « works/changes/ ».
Map<String, dynamic> changes(
  List<Map<String, dynamic>> works, {
  int seq = 1,
  bool more = false,
  bool reset = false,
  List<String> removed = const [],
}) => {
  'seq': seq,
  'more': more,
  'reset': reset,
  'works': works,
  'removed': removed,
};

/// Taille d'un petit téléphone Android, le cas le plus serré.
Future<void> startApp(
  WidgetTester tester,
  FakeServer server,
  MemoryStore store, {
  Size size = const Size(360, 740),
  FakeSound? sound,
  QueryExecutor? memory,
  FakeDevice? device,
  FakeSound? preview,
  FakeTools? tools,
  DownloadsController? downloads,
  Future<Uint8List?> Function()? picture,
  Duration opening = Duration.zero,
}) async {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  final database = AppDatabase(memory ?? NativeDatabase.memory());
  addTearDown(database.close);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        openingTimeProvider.overrideWithValue(opening),
        soundProvider.overrideWithValue(sound ?? FakeSound()),
        newSoundProvider.overrideWithValue(() => preview ?? FakeSound()),
        audioToolsProvider.overrideWithValue(tools ?? FakeTools()),
        deviceProvider.overrideWithValue(device ?? FakeDevice()),
        if (picture != null) picturePickerProvider.overrideWithValue(picture),
        if (downloads != null) downloadsProvider.overrideWith(() => downloads),
        databaseProvider.overrideWithValue(database),
        secretStoreProvider.overrideWithValue(store),
        httpClientProvider.overrideWithValue(server.client),
      ],
      child: const App(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Touche un bouton qui lit de vrais fichiers : il lui faut le vrai temps, pas
/// celui des essais. Attend `next`, dix secondes au plus.
Future<void> press(WidgetTester tester, String label, [Finder? next]) async {
  await tester.ensureVisible(find.text(label));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.runAsync(() async {
    await tester.tap(find.text(label));
    for (
      var i = 0;
      i < (next == null ? 10 : 500) && (next?.evaluate().isEmpty ?? true);
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Ce qui s'enregistre encore finit aussi dans le vrai temps.
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    }
  });
  // Pas « settle » : un bouton peut tourner derrière une question.
  await tester.pump(const Duration(seconds: 1));
}

/// Dossier effacé à la fin, même si Windows le libère un peu tard.
Directory temporaryFolder() {
  final folder = Directory.systemTemp.createTempSync();
  addTearDown(() async {
    for (var i = 0; folder.existsSync(); i++) {
      try {
        folder.deleteSync(recursive: true);
      } on FileSystemException {
        if (i == 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });
  return folder;
}

/// Vraies polices : sans elles, les débordements mesurés seraient faux.
Future<void> loadFonts() async {
  for (final name in ['Figtree', 'Gloock']) {
    final loader = FontLoader(name)
      ..addFont(rootBundle.load('assets/fonts/$name.ttf'));
    await loader.load();
  }
}

/// Photo de l'écran, seulement avec --dart-define=CAPTURES=true.
Future<void> capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('CAPTURES')) return;
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/captures/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// Les trois points d'un onglet, puis une ligne du menu.
Future<void> openMenu(WidgetTester tester, String line) async {
  await tester.tap(find.byTooltip('Menu').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(line).last);
  await tester.pumpAndSettle();
}
