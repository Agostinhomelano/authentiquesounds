import 'dart:async';
import 'dart:convert';

import 'package:authentic_sounds/app.dart';
import 'package:authentic_sounds/core/api.dart';
import 'package:authentic_sounds/features/player/sound.dart';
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
    if (broken) throw Exception('réseau coupé');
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
}) => {
  'id': id,
  'version': 'v1',
  'kind': kind,
  'scope': voice == null ? 'FULL' : 'PART',
  'voice': voice,
  'text': text,
  'language': text.isEmpty ? '' : 'Français',
  'sync_group_id': sync,
  'published_at': '2026-12-28T10:00:00Z',
  'files': text.isNotEmpty
      ? <Object>[]
      : [
          {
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

Map<String, dynamic> page(List<Map<String, dynamic>> works, {String? next}) => {
  'count': next == null ? works.length : works.length + 1,
  'next': next,
  'previous': null,
  'results': works,
};

/// Taille d'un petit téléphone Android, le cas le plus serré.
Future<void> startApp(
  WidgetTester tester,
  FakeServer server,
  MemoryStore store, {
  Size size = const Size(360, 740),
  FakeSound? sound,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        soundProvider.overrideWithValue(sound ?? FakeSound()),
        secretStoreProvider.overrideWithValue(store),
        httpClientProvider.overrideWithValue(server.client),
      ],
      child: const App(),
    ),
  );
  await tester.pumpAndSettle();
}

/// Vraies polices : sans elles, les débordements mesurés seraient faux.
Future<void> loadFonts() async {
  for (final name in ['Figtree', 'Gloock']) {
    final loader = FontLoader(name)
      ..addFont(rootBundle.load('assets/fonts/$name.ttf'));
    await loader.load();
  }
}
