import 'dart:io';

import 'package:authentic_sounds/core/storage/database.dart';
import 'package:authentic_sounds/features/library/song_page.dart';
import 'package:authentic_sounds/features/player/player.dart';
import 'package:authentic_sounds/features/player/queue.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  late Directory folder;
  late File disk;
  late FakeServer server;
  late List<Map<String, dynamic>> songs;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('file');
    disk = File('${folder.path}/s.sqlite');
    addTearDown(() => folder.deleteSync(recursive: true));
    songs = [
      for (var i = 1; i < 7; i++)
        song(
          id: 'w$i',
          title: 'Chant $i',
          resources: [
            resource('s$i', 'AUDIO', voice: 'S'),
            resource('a$i', 'AUDIO', voice: 'A'),
          ],
        ),
    ];
    server = FakeServer({
      'GET works/changes/': (_) => (200, changes(songs)),
      'GET categories/': (_) => (200, <Object>[]),
    });
  });

  /// Une nouvelle ouverture, avec la mémoire du même téléphone.
  Future<FakeSound> start(WidgetTester tester) async {
    final sound = FakeSound();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await startApp(
      tester,
      server,
      MemoryStore({'intro_seen': '1'}),
      sound: sound,
      memory: NativeDatabase(disk),
    );
    return sound;
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what.last);
    await tester.pumpAndSettle();
    await tester.tap(what.last);
    await tester.pumpAndSettle();
  }

  String last(FakeSound sound) => sound.loaded.last.$1.split('/')[4];

  testWidgets('l’application rouverte retrouve le dernier chant', (
    tester,
  ) async {
    var sound = await start(tester);
    expect(find.byTooltip('Lecture'), findsNothing);
    await tap(tester, find.text('Chant 2'));
    await tap(tester, find.byTooltip('Écouter Alto'));
    sound.advanceTo(const Duration(seconds: 75));
    await tester.pumpAndSettle();

    // Fermée d'un coup, puis rouverte : en pause, et rien n'est chargé.
    sound = await start(tester);
    expect(find.text('Reprendre à 1:15'), findsOneWidget);
    final line = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(line.value, greaterThan(0));
    expect(sound.loaded, isEmpty);
    expect(find.text('En pause'), findsOneWidget);
    await capture(tester, 'reprendre');
    await tap(tester, find.text('Reprendre à 1:15'));
    expect(find.text('1:15'), findsOneWidget);
    await tap(tester, find.byTooltip('Avancer de 10 secondes'));
    expect(find.text('1:25'), findsOneWidget);
    expect(sound.loaded, isEmpty);
    await tap(tester, find.byTooltip('Lecture'));
    expect(last(sound), 'a2');
    expect(sound.loaded.single.$2, const Duration(seconds: 85));
    expect(sound.playing, isTrue);

    // Le lecteur fermé avec la croix : le chant revient à l'ouverture.
    await tap(tester, find.byTooltip('Réduire le lecteur'));
    await tap(tester, find.byTooltip('Fermer le lecteur'));
    expect(find.byTooltip('Fermer le lecteur'), findsNothing);
    sound = await start(tester);
    expect(find.text('Reprendre à 1:25'), findsOneWidget);

    // Le chant a été retiré entre-temps : le lecteur reste vide, sans erreur.
    final base = AppDatabase(NativeDatabase(disk));
    await base.customStatement("DELETE FROM songs WHERE id = 'w2'");
    await base.close();
    songs.removeAt(1);
    sound = await start(tester);
    expect(find.byTooltip('Fermer le lecteur'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('choisir les chants à écouter ensuite', (tester) async {
    var sound = await start(tester);
    Future<void> choose(String name, String action) async {
      await tap(tester, find.byTooltip('Options pour $name'));
      await tap(tester, find.text(action));
    }

    List<String> next() => [
      for (final line in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(ReorderableListView),
          matching: find.textContaining('Chant'),
        ),
      ))
        line.data!,
    ];

    // Rien dans le lecteur : le chant démarre.
    await choose('Chant 1', 'Lire ensuite');
    expect(last(sound), 's1');
    await tester.longPress(find.text('Chant 3'));
    await tester.pumpAndSettle();
    await capture(tester, 'options-chant');
    await tap(tester, find.text('Ajouter à la file d’attente'));
    await choose('Chant 5', 'Ajouter à la file d’attente');
    await choose('Chant 4', 'Lire ensuite');
    await tap(tester, find.byTooltip('Pause'));
    await tap(tester, find.text('Soprano · Arrangement original'));
    await tap(tester, find.byTooltip('File d’attente'));
    expect(next(), ['Chant 4', 'Chant 3', 'Chant 5']);
    await capture(tester, 'file-attente');
    await tap(tester, find.byTooltip('Retirer Chant 3'));
    expect(next(), ['Chant 4', 'Chant 5']);

    // La suite aussi est retrouvée, et rangée à la main.
    sound = await start(tester);
    await tap(tester, find.text('Soprano · Arrangement original'));
    await tap(tester, find.byTooltip('File d’attente'));
    expect(next(), ['Chant 4', 'Chant 5']);
    final grips = find.byType(ReorderableDragStartListener);
    await tester.timedDrag(
      grips.last,
      tester.getCenter(grips.first) -
          tester.getCenter(grips.last) -
          const Offset(0, 20),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(next(), ['Chant 5', 'Chant 4']);
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.byTooltip('Chant suivant'));
    expect(last(sound), 's5');

    // Ouvrir un autre chant garde ceux qu'on a choisis, juste après lui.
    await tap(tester, find.byTooltip('Réduire le lecteur'));
    expect(tester.widget<SongPage>(find.byType(SongPage)).id, 'w5');
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Chant 6'));
    await tap(tester, find.byTooltip('Écouter Alto'));
    sound.finish();
    await tester.pumpAndSettle();
    expect(last(sound), 'a4');
    await tap(tester, find.byTooltip('File d’attente'));
    expect(find.byType(QueuePage), findsOneWidget);
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.byTooltip('Réduire le lecteur'));
    expect(tester.widget<SongPage>(find.byType(SongPage)).id, 'w4');
    expect(tester.takeException(), isNull);
  });

  testWidgets('aléatoire : tous les chants, puis l’ordre d’avant', (
    tester,
  ) async {
    var sound = await start(tester);
    PlayerController player() =>
        ProviderScope.containerOf(tester.element(find.byType(Scaffold).last))
            .read(playerProvider.notifier);
    await tap(tester, find.text('Chant 2'));
    await tap(tester, find.byTooltip('Écouter Alto'));
    final plain = player().upcoming;
    expect(plain.toSet(), {'w1', 'w3', 'w4', 'w5', 'w6'});

    // Les chants choisis passent avant le mélange ; rien ne manque.
    player().enqueue('w5', first: true);
    await tap(tester, find.text('Aléatoire'));
    expect(player().upcoming.first, 'w5');
    expect(player().upcoming.toSet(), plain.toSet());
    final heard = {'a2'};
    for (var i = 0; i < plain.length; i++) {
      sound.finish();
      await tester.pumpAndSettle();
      heard.add(last(sound));
    }
    expect(heard, hasLength(plain.length + 1));

    // Le choix et le mélange sont retrouvés à la réouverture.
    final mixed = player().upcoming;
    sound = await start(tester);
    expect(player().order, PlayOrder.shuffle);
    expect(player().upcoming, mixed);

    // Un chant retiré ne revient pas avec l'ordre d'avant.
    player().removeNext(mixed.first);
    player().setOrder(PlayOrder.normal);
    final now = player().upcoming;
    expect(now.toSet(), mixed.skip(1).toSet());
    expect(player().upcoming, isNot(contains(mixed.first)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('grands caractères : la file ne déborde pas', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await start(tester);
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Chant 1'));
    await tap(tester, find.byTooltip('Écouter Alto'));
    await tap(tester, find.byTooltip('File d’attente'));
    expect(find.text('À suivre'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
