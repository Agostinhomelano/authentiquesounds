import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/app.dart';
import 'package:authentic_sounds/features/library/models.dart';
import 'package:authentic_sounds/features/player/listens.dart';
import 'package:authentic_sounds/features/player/player.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  late File disk;
  late FakeServer server;
  late FakeSound sound;

  setUp(() {
    final folder = Directory.systemTemp.createTempSync('ecoutes');
    addTearDown(() => folder.deleteSync(recursive: true));
    disk = File('${folder.path}/s.sqlite');
    server = FakeServer({
      'GET works/changes/': (_) => (
        200,
        changes([
          for (var i = 1; i < 4; i++)
            song(
              id: 'w$i',
              title: 'Chant $i',
              resources: [
                resource('s$i', 'AUDIO', voice: 'S'),
                resource('a$i', 'AUDIO', voice: 'A'),
              ],
            ),
        ]),
      ),
      'GET categories/': (_) => (200, <Object>[]),
    });
  });

  Future<ProviderContainer> start(WidgetTester tester, {String? as}) async {
    if (as != null) {
      final me = {...member(), 'id': as};
      server.routes['POST auth/refresh/'] = (_) =>
          (200, {'access': 'a', 'refresh': 'r'});
      server.routes['GET me/'] = (_) => (200, me);
    }
    sound = FakeSound();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await startApp(
      tester,
      server,
      MemoryStore({
        'intro_seen': '1',
        if (as != null) ...{
          'refresh_token': 'r',
          'member': jsonEncode({...member(), 'id': as}),
        },
      }),
      sound: sound,
      memory: NativeDatabase(disk),
    );
    return ProviderScope.containerOf(tester.element(find.byType(App)));
  }

  Future<Map<String, int>> counts(ProviderContainer box) async => {
    for (final MapEntry(:key, :value) in (await box.read(
      listensProvider.future,
    )).entries)
      key: value.length,
  };

  /// Laisse le chant avancer seconde par seconde.
  Future<void> hear(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      sound.advanceTo(sound.position + const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
  }

  Future<void> play(
    WidgetTester tester,
    ProviderContainer box,
    String id,
  ) async {
    box.read(playerProvider.notifier).enqueue(id, first: true);
    if (box.read(playerProvider) != null) {
      await box.read(playerProvider.notifier).jumpTo(id);
    }
    await tester.pumpAndSettle();
    expect(box.read(playerProvider)!.work.id, id);
    expect(box.read(playerProvider)!.playing, isTrue);
  }

  testWidgets('une écoute compte après 30 secondes entendues', (tester) async {
    final box = await start(tester);
    final player = box.read(playerProvider.notifier);
    await play(tester, box, 'w1');
    await hear(tester, 29);
    expect(await counts(box), isEmpty);
    // Avancer dans le chant n'est pas l'écouter.
    for (var i = 0; i < 6; i++) {
      await player.forward();
    }
    await tester.pumpAndSettle();
    expect(await counts(box), isEmpty);
    // En pause, rien ne s'ajoute.
    await player.toggle();
    await hear(tester, 3);
    expect(await counts(box), isEmpty);
    await player.toggle();
    await tester.pumpAndSettle();
    await hear(tester, 1);
    expect(await counts(box), {'w1': 1});
    // Une seule fois par écoute, même en changeant de voix.
    await player.chooseVoice('A');
    await tester.pumpAndSettle();
    await hear(tester, 60);
    expect(await counts(box), {'w1': 1});

    // Passer vite d'un chant à l'autre ne compte pas.
    await play(tester, box, 'w2');
    await hear(tester, 10);
    await play(tester, box, 'w3');
    await hear(tester, 30);
    expect(await counts(box), {'w1': 1, 'w3': 1});

    // Répéter le chant compte de nouveau, à chaque tour.
    player.setOrder(PlayOrder.repeat);
    sound.finish();
    await tester.pumpAndSettle();
    await hear(tester, 30);
    expect(await counts(box), {'w1': 1, 'w3': 2});
    expect(tester.takeException(), isNull);
  });

  testWidgets('les écoutes restent sur l’appareil, à chacun les siennes', (
    tester,
  ) async {
    var box = await start(tester, as: 'esther');
    await play(tester, box, 'w1');
    await hear(tester, 30);
    expect(await counts(box), {'w1': 1});
    box = await start(tester, as: 'jean');
    expect(await counts(box), isEmpty);
    box = await start(tester, as: 'esther');
    expect(await counts(box), {'w1': 1});

    // Les vieilles écoutes s'effacent, et leur nombre est limité.
    final listens = box.read(listensProvider.notifier);
    final today = DateTime.now();
    await listens.add('w2', today.add(const Duration(days: 200)));
    expect(await counts(box), {'w2': 1});
    for (var i = 0; i < 105; i++) {
      await listens.add('w3', today.add(Duration(days: 200, minutes: i)));
    }
    expect(await counts(box), {'w2': 1, 'w3': 100});
  });

  test('chant court : la moitié suffit', () {
    final heard = <String>[];
    final counter = ListenCounter(heard.add);
    final work = WorkDetail.fromJson(
      song(resources: [resource('s', 'AUDIO', voice: 'S')]),
    );
    final version = work.versions.single;
    counter.follow(
      Playback(
        work,
        version,
        version.audios.single,
        playing: true,
        loading: false,
        realDuration: const Duration(seconds: 20),
      ),
    );
    for (var i = 1; i < 10; i++) {
      counter.advance(Duration(seconds: i));
    }
    expect(heard, isEmpty);
    counter.advance(const Duration(seconds: 10));
    expect(heard, ['w1']);
  });
}
