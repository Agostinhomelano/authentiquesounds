import 'dart:convert';

import 'package:authentic_sounds/app.dart';
import 'package:authentic_sounds/features/library/models.dart';
import 'package:authentic_sounds/features/library/suggestions.dart';
import 'package:authentic_sounds/features/player/mini_player.dart';
import 'package:authentic_sounds/features/player/player_bar.dart';
import 'package:authentic_sounds/features/player/player_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  final songs = [
    for (var i = 1; i < 9; i++)
      song(
        id: 'w$i',
        title: 'Chant $i',
        resources: [
          resource('f$i', 'AUDIO'),
          if (i == 2) resource('s$i', 'AUDIO', voice: 'S'),
          resource('l$i', 'LYRICS', text: 'Une phrase\nUne autre'),
        ],
      ),
  ];

  Future<FakeServer> start(
    WidgetTester tester,
    Size size, {
    Map<String, dynamic> me = const {'voice': 'S'},
  }) async {
    final server = FakeServer({
      'GET works/changes/': (_) => (200, changes(songs)),
      'GET categories/': (_) => (200, <Object>[]),
      'GET lists/': (_) => (200, <Object>[]),
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'GET me/': (_) => (200, member(me)),
      'PATCH me/': (request) =>
          (200, member({...me, ...jsonDecode(request.body) as Map})),
    });
    await startApp(
      tester,
      server,
      MemoryStore({
        'intro_seen': '1',
        'refresh_token': 'r',
        'member': jsonEncode(member(me)),
      }),
      size: size,
    );
    return server;
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).first);
    await tester.pumpAndSettle();
  }

  List<String> pages(WidgetTester tester) => openedPages(
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider),
  );

  for (final (name, size) in [
    ('tablette', const Size(768, 1024)),
    ('petit-pc', const Size(1024, 560)),
    ('pc', const Size(1366, 768)),
    ('grand-pc', const Size(1920, 1000)),
  ]) {
    testWidgets('Menu sur le côté et lecteur en bas : $name', (tester) async {
      await start(tester, size);
      await capture(tester, '$name-accueil');
      for (final (label, path) in [
        ('Bibliothèque', '/library'),
        ('Recherche', '/search'),
        ('Playlists', '/lists'),
        ('Téléchargements', '/downloads'),
        ('Paramètres', '/settings'),
      ]) {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
        expect(pages(tester), [path]);
        await capture(tester, '$name-${path.substring(1)}');
      }

      await tester.tap(find.text('Bibliothèque').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chant 3').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Écouter Complet'));
      await tester.tap(find.byTooltip('Écouter Complet'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(find.byType(PlayerBar), findsNothing);
      await capture(tester, '$name-lecteur');

      // Le menu mène où il dit, sans repasser par la page du chant.
      await tester.tap(find.text('Bibliothèque').first);
      await tester.pumpAndSettle();
      expect(pages(tester), ['/library']);
      expect(find.byType(PlayerBar), findsOneWidget);
      expect(find.byTooltip('Fermer le lecteur'), findsOneWidget);
      await capture(tester, '$name-barre');

      // Ensuite, réduire le lecteur montre toujours la page du chant.
      await tester.tap(find.text('Complet · Arrangement original'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Réduire le lecteur'));
      await tester.pumpAndSettle();
      expect(pages(tester).last, '/song/w3');
      await tester.tap(find.text('Bibliothèque').first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Chant 3').first);
      await tester.pumpAndSettle();
      await capture(tester, '$name-chant');
      await tester.tap(find.byTooltip('Paroles'));
      await tester.pumpAndSettle();
      expect(pages(tester).last, '/sing');
      await capture(tester, '$name-paroles');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('Un téléphone, même couché, garde ses onglets', (tester) async {
    await start(tester, const Size(860, 400));
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.text('Téléchargements'), findsNothing);
  });

  testWidgets('La page reste ouverte quand la fenêtre change de taille', (
    tester,
  ) async {
    await start(tester, const Size(1366, 768));
    await tester.tap(find.text('Recherche').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'chant 4');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(pages(tester), ['/search']);
    expect(find.text('chant 4'), findsOneWidget);
    expect(find.text('1 chant'), findsOneWidget);
  });

  testWidgets('Quitter une page qui pose une question la pose aussi', (
    tester,
  ) async {
    await start(tester, const Size(1366, 768));
    await tester.tap(find.byTooltip('Options pour Chant 8').first);
    await tester.pumpAndSettle();
    expect(find.text('Lire ensuite'), findsOneWidget);
    await tester.tap(find.text('Paramètres').first, warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paramètres').first);
    await tester.pumpAndSettle();
    expect(pages(tester), ['/settings']);
  });

  testWidgets('L’accueil demande la voix, puis propose des chants', (
    tester,
  ) async {
    final server = await start(
      tester,
      const Size(360, 740),
      me: const {'voice': ''},
    );
    expect(find.text('Pour toi'), findsNothing);
    await tapText(tester, 'Soprano');
    await capture(tester, 'voix-question');
    await tapText(tester, 'Valider');
    expect(server.paths, contains('PATCH me/'));
    expect(find.text('Quelle est ta voix ?'), findsNothing);
    expect(find.text('Pour toi'), findsOneWidget);
    expect(find.text('Avec la voix Soprano'), findsOneWidget);
    await capture(tester, 'voix-pour-toi');
  });

  test('La voix passe devant, puis les goûts, puis le nouveau', () {
    Work work(String id, String category) => Work.fromJson({
      ...song(id: id, title: id, resources: [resource('r$id', 'AUDIO')]),
      'category': category,
    });
    final all = [
      work('neuf', 'Noël'),
      work('aime', 'Adoration'),
      work('voix', 'Noël'),
      work('connu', 'Adoration'),
    ];
    final found = suggest(
      all,
      voice: 'S',
      own: {'voix'},
      favorites: {'connu'},
      listens: {'connu': 6},
    );
    expect(
      [for (final s in found) s.work.id],
      ['voix', 'aime', 'neuf', 'connu'],
    );
    expect(found.first.why, 'Avec la voix Soprano');
    expect(found[2].why, 'À découvrir');
  });
}
