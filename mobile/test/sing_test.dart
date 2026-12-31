import 'dart:convert';

import 'package:authentic_sounds/features/player/player.dart';
import 'package:authentic_sounds/features/player/sing_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  const verses =
      'Au lever du jour\nnous venons chanter\n\n'
      'Refrain\nChantons d’une voix\net d’un seul cœur\n\n'
      'Ta lumière brille\nsur notre chemin\njusqu’au matin\n'
      'Le vent se lève\nla route est longue\nle chant demeure';

  late FakeServer server;
  late FakeSound sound;
  late Map<String, dynamic> cues;

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<ProviderContainer> open(
    WidgetTester tester, {
    String role = 'DIRIGEANT',
    Size size = const Size(360, 740),
  }) async {
    sound = FakeSound();
    server = FakeServer({
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'GET me/': (_) => (200, member({'role': role})),
      'GET works/changes/': (_) => (
        200,
        changes([
          song(
            title: 'Un chant',
            resources: [
              resource('full', 'AUDIO', cues: cues),
              resource('text', 'LYRICS', text: verses),
            ],
          ),
        ], seq: cues.isEmpty ? 1 : 2),
      ),
      'GET categories/': (_) => (200, <Object>[]),
      'GET works/w1/edit/': (_) => (
        200,
        {
          'work': true,
          'resources': ['full', 'text'],
        },
      ),
    });
    await startApp(
      tester,
      server,
      MemoryStore({'intro_seen': '1', 'refresh_token': 'r'}),
      sound: sound,
      size: size,
    );
    await tap(tester, find.text('Bibliothèque'));
    await tap(tester, find.text('Un chant').last);
    final box = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).last),
    );
    box.read(playerProvider.notifier).enqueue('w1', first: true);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Pause').last);
    await tap(tester, find.text('Complet · Arrangement original').last);
    await tester.ensureVisible(find.text('Paroles'));
    await tester.pumpAndSettle();
    await capture(tester, 'lecteur');
    await tap(tester, find.text('Paroles'));
    expect(find.byType(SingPage), findsOneWidget);
    return box;
  }

  Color? colorOf(WidgetTester tester, String line) =>
      DefaultTextStyle.of(tester.element(find.text(line))).style.color;
  bool sung(WidgetTester tester, String line) =>
      colorOf(tester, line) == Colors.white;

  testWidgets('les paroles suivent le chant', (tester) async {
    cues = {
      'lines': 10,
      'at': [
        [5000, 0],
        [9000, 1],
        [12000, 2],
        [16000, 3],
        [20000, 9],
        [30000, 2],
      ],
    };
    final box = await open(tester, role: 'CHORISTE');
    Future<void> at(int seconds) async {
      sound.advanceTo(Duration(seconds: seconds));
      await tester.pumpAndSettle();
    }

    await at(2);
    expect(sung(tester, 'Au lever du jour'), isFalse);
    await at(10);
    expect(sung(tester, 'nous venons chanter'), isTrue);
    expect(colorOf(tester, 'sur notre chemin'), isNot(Colors.white));
    await capture(tester, 'paroles-suivies');
    // La dernière phrase vient à l'écran toute seule, puis le refrain revient.
    await at(21);
    expect(sung(tester, 'le chant demeure'), isTrue);
    expect(find.text('le chant demeure').hitTestable(), findsOneWidget);
    await at(31);
    expect(sung(tester, 'Chantons d’une voix'), isTrue);
    expect(find.text('Chantons d’une voix').hitTestable(), findsOneWidget);

    // Toucher une phrase y va, au passage le plus proche.
    await tap(tester, find.text('Chantons d’une voix'));
    expect(sound.position, const Duration(seconds: 30));
    await tap(tester, find.text('nous venons chanter'));
    expect(sound.position, const Duration(seconds: 9));
    expect(box.read(playerProvider)!.failed, isFalse);
    // Seul un dirigeant peut changer les repères.
    expect(find.text('Refaire le défilement'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un dirigeant cale les paroles une fois pour tous', (
    tester,
  ) async {
    cues = {};
    await open(tester, size: const Size(320, 568));
    // Sans repères, tout se lit normalement et rien ne se touche.
    expect(sung(tester, 'Au lever du jour'), isTrue);
    await tap(tester, find.text('Faire défiler avec le chant'));
    expect(sound.position, Duration.zero);
    await tap(tester, find.text('Commencer'));
    Future<void> next(int seconds) async {
      sound.advanceTo(Duration(seconds: seconds));
      await tester.pump();
      await tap(tester, find.text('Phrase suivante'));
    }

    await next(4);
    await next(8);
    await next(12);
    await capture(tester, 'paroles-caler');
    // Une erreur : on l'annule, le chant revient un peu avant.
    await tap(tester, find.byTooltip('Annuler la dernière phrase'));
    expect(sound.position, const Duration(milliseconds: 8800));
    await next(13);
    // Le début revient : on touche la phrase elle-même.
    sound.advanceTo(const Duration(seconds: 20));
    await tester.pump();
    await tester.ensureVisible(find.text('Au lever du jour').last);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Au lever du jour').last);

    // Partir demande confirmation.
    await tap(tester, find.byTooltip('Quitter'));
    await tap(tester, find.text('Continuer'));
    server.routes['PATCH resources/full/'] = (request) {
      cues = (jsonDecode(request.body) as Map)['cues'] as Map<String, dynamic>;
      return (200, <String, Object>{});
    };
    await tap(tester, find.text('Enregistrer'));
    expect(cues, {
      'lines': 10,
      'at': [
        [3800, 0],
        [7800, 1],
        [12800, 2],
        [19800, 0],
      ],
    });
    expect(find.byType(TimingPage), findsNothing);
    expect(find.text('Refaire le défilement'), findsOneWidget);
    expect(sung(tester, 'Au lever du jour'), isTrue);
    expect(colorOf(tester, 'nous venons chanter'), isNot(Colors.white));
    expect(tester.takeException(), isNull);
  });
}
