import 'dart:convert';

import 'package:authentic_sounds/app.dart';
import 'package:authentic_sounds/core/api.dart';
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
}) => {
  'id': id,
  'version': 'v1',
  'kind': kind,
  'scope': voice == null ? 'FULL' : 'PART',
  'voice': voice,
  'text': text,
  'language': text.isEmpty ? '' : 'Français',
  'published_at': '2026-12-28T10:00:00Z',
  'files': text.isNotEmpty
      ? <Object>[]
      : [
          {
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
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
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
