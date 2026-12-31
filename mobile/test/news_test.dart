import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/app.dart';
import 'package:authentic_sounds/core/widgets.dart';
import 'package:authentic_sounds/features/library/news.dart';
import 'package:authentic_sounds/features/library/repository.dart';
import 'package:authentic_sounds/features/lists/lists.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  late File disk;
  late FakeServer server;
  late List<Map<String, dynamic>> songs;
  late List<Map<String, dynamic>> events;
  late Map<String, dynamic> me;

  Map<String, dynamic> work(int i) =>
      song(id: 'w$i', title: 'Chant $i', resources: [resource('f$i', 'AUDIO')]);
  Map<String, dynamic> event(String id, {bool mine = false}) => {
    'id': id,
    'kind': 'ACTIVITY',
    'title': 'Concert $id',
    'date': null,
    'is_shared': true,
    'owner': 'Jean Mukendi',
    'mine': mine,
    'works': ['w1'],
  };

  setUp(() {
    disk = File('${temporaryFolder().path}/n.sqlite');
    songs = [work(1), work(2)];
    events = [event('e1')];
    me = member({'voice': 'X'});
    server = FakeServer({
      'GET works/changes/': (_) => (200, changes(songs, seq: songs.length)),
      'GET categories/': (_) => (200, <Object>[]),
      'GET lists/': (_) => (200, events),
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'GET me/': (_) => (200, me),
      'GET leader-requests/': (_) =>
          (200, {'count': 2, 'next': null, 'results': <Object>[]}),
    });
  });

  Future<ProviderContainer> start(
    WidgetTester tester, {
    Size size = const Size(360, 740),
  }) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await startApp(
      tester,
      server,
      MemoryStore({
        'intro_seen': '1',
        'refresh_token': 'r',
        'member': jsonEncode(me),
      }),
      size: size,
      memory: NativeDatabase(disk),
    );
    return ProviderScope.containerOf(tester.element(find.byType(App)));
  }

  Future<void> refresh(WidgetTester tester, ProviderContainer box) async {
    await box.read(catalogueProvider.notifier).refresh();
    await box.read(listsProvider.notifier).refresh();
    await tester.pumpAndSettle();
  }

  Map<String, int> badges(ProviderContainer box) => box.read(badgesProvider);

  testWidgets('Un chant et un événement nouveaux se voient, puis s’effacent', (
    tester,
  ) async {
    var box = await start(tester);
    // Première visite : rien n'est « nouveau ».
    expect(badges(box), {'/home': 0, '/library': 0, '/lists': 0});
    expect(find.byType(CountPill), findsNothing);

    songs = [...songs, work(3), work(4)];
    events = [...events, event('e2'), event('e3', mine: true)];
    await refresh(tester, box);
    expect(badges(box), {'/home': 0, '/library': 2, '/lists': 1});
    expect(find.byType(CountPill), findsNWidgets(2));
    await capture(tester, 'pastilles-accueil');

    // Toujours là après une fermeture.
    box = await start(tester);
    expect(badges(box), {'/home': 0, '/library': 2, '/lists': 1});

    // L'onglet ouvert : le nombre part, « Nouveau » reste sur les chants.
    await tester.tap(find.text('Bibliothèque'));
    await tester.pumpAndSettle();
    expect(badges(box)['/library'], 0);
    expect(box.read(newsProvider).songs, {'w3', 'w4'});
    await capture(tester, 'pastilles-bibliotheque');
    await tester.tap(find.text('Chant 3').last);
    await tester.pumpAndSettle();
    expect(box.read(newsProvider).songs, {'w4'});
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();

    // Sur les playlists, il faut aller voir les événements.
    await tester.tap(find.text('Playlists').last);
    await tester.pumpAndSettle();
    expect(badges(box)['/lists'], 1);
    await capture(tester, 'pastilles-playlists');
    await tester.tap(find.text('Événements').last);
    await tester.pumpAndSettle();
    expect(badges(box)['/lists'], 0);
    expect(find.text('Nouveau'), findsOneWidget);
    await tester.tap(find.text('Concert e2').last);
    await tester.pumpAndSettle();
    expect(box.read(newsProvider).events, isEmpty);

    box = await start(tester);
    expect(badges(box), {'/home': 0, '/library': 0, '/lists': 0});
    expect(box.read(newsProvider).songs, {'w4'});
  });

  testWidgets('Un chant retiré ou envoyé par le membre ne compte pas', (
    tester,
  ) async {
    final box = await start(tester);
    await box.read(newsProvider.notifier).mine('w5');
    songs = [...songs, work(3), work(5)];
    await refresh(tester, box);
    expect(badges(box)['/library'], 1);
    server.routes['GET works/changes/'] = (_) =>
        (200, changes(const [], seq: 9, removed: ['w3']));
    await refresh(tester, box);
    expect(badges(box)['/library'], 0);
  });

  testWidgets('Chaque compte a ses pastilles', (tester) async {
    var box = await start(tester);
    songs = [...songs, work(3)];
    await refresh(tester, box);
    expect(badges(box)['/library'], 1);
    me = member({'id': 'u2', 'voice': 'X'});
    box = await start(tester);
    expect(badges(box)['/library'], 0);
  });

  testWidgets('Sur ordinateur, un dirigeant voit ce qui l’attend', (
    tester,
  ) async {
    me = member({'role': 'DIRIGEANT', 'voice': 'X'});
    final box = await start(tester, size: const Size(1366, 768));
    songs = [...songs, work(3)];
    await refresh(tester, box);
    expect(badges(box), {'/home': 2, '/library': 1, '/lists': 0});
    expect(find.byType(CountPill), findsNWidgets(2));
    await capture(tester, 'pastilles-pc');
  });
}
