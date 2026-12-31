import 'package:authentic_sounds/app.dart';
import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/features/downloads/downloads.dart';
import 'package:authentic_sounds/features/library/home_page.dart';
import 'package:authentic_sounds/features/library/models.dart';
import 'package:authentic_sounds/features/library/song_page.dart';
import 'package:authentic_sounds/features/player/player.dart';
import 'package:authentic_sounds/features/player/player_page.dart';
import 'package:authentic_sounds/features/player/sound.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

String file(String id) => '/api/v1/resources/$id/files/1/';

void main() {
  setUpAll(loadFonts);

  final json = song(
    resources: [
      resource('full', 'AUDIO', sync: 'g1'),
      resource('sop', 'AUDIO', voice: 'S'),
      resource('alto', 'AUDIO', voice: 'A', sync: 'g1'),
      resource('text', 'LYRICS', text: 'Ta grâce m’a trouvé'),
    ],
  );

  group('moteur', () {
    late FakeSound sound;
    late ProviderContainer box;
    late PlayerController player;
    final work = WorkDetail.fromJson(json);
    final version = work.versions.single;

    Playback now() => box.read(playerProvider)!;
    Future<void> settle() => Future<void>.delayed(Duration.zero);
    Future<void> open(String voice) async {
      await player.open(work, version, version.find('AUDIO', voice)!);
      await settle();
    }

    var kept = <String, Uri>{};

    setUp(() {
      kept = {};
      sound = FakeSound();
      box = ProviderContainer.test(
        overrides: [
          soundProvider.overrideWithValue(sound),
          keptAudioProvider.overrideWithValue((id) async => kept[id]),
        ],
      );
      box.listen(playerProvider, (_, _) {});
      player = box.read(playerProvider.notifier);
    });

    test('lecture, pause, et rouvrir la même voix ne recommence pas', () async {
      await open('S');
      expect(sound.loaded, [(file('sop'), Duration.zero)]);
      expect(now().playing, isTrue);
      await open('S');
      expect(sound.loaded, hasLength(1));
      await player.toggle();
      await settle();
      expect(now().playing, isFalse);
      await player.toggle();
      await settle();
      expect(now().playing, isTrue);
    });

    test('avancer et reculer restent dans le chant', () async {
      await open('S');
      await player.back();
      expect(sound.position, Duration.zero);
      await player.forward();
      expect(sound.position, const Duration(seconds: 10));
      await player.seek(const Duration(seconds: 250));
      await player.forward();
      expect(sound.position, const Duration(seconds: 252));
    });

    test('la position suit seulement entre voix synchronisées', () async {
      await open('FULL');
      sound.advanceTo(const Duration(seconds: 40));
      await player.chooseVoice('A');
      expect(sound.loaded.last, (file('alto'), const Duration(seconds: 40)));
      await player.chooseVoice('S');
      expect(sound.loaded.last, (file('sop'), Duration.zero));
      await player.chooseVoice('B');
      expect(now().audio.voice, 'S');
    });

    test('changer de voix en pause ne lance pas le son', () async {
      await open('FULL');
      await player.toggle();
      await player.chooseVoice('A');
      await settle();
      expect(now().audio.voice, 'A');
      expect(now().playing, isFalse);
    });

    test('fin du chant : la lecture repart du début', () async {
      await open('S');
      sound.advanceTo(const Duration(seconds: 252));
      sound.finish();
      await settle();
      expect(now().finished, isTrue);
      expect(now().playing, isFalse);
      await player.toggle();
      await settle();
      expect(sound.position, Duration.zero);
      expect(now().playing, isTrue);
      expect(sound.playing, isTrue);
    });

    test('coupure : on reprend au même endroit', () async {
      await open('S');
      sound.advanceTo(const Duration(seconds: 90));
      sound.cut();
      expect(now().failed, isTrue);
      sound.broken = true;
      await player.retry();
      expect(now().failed, isTrue);
      sound.broken = false;
      await player.retry();
      await settle();
      expect(sound.loaded.last, (file('sop'), const Duration(seconds: 90)));
      expect(now().failed, isFalse);
      expect(now().playing, isTrue);
    });

    test('le fichier du téléphone passe avant Internet', () async {
      kept['sop'] = Uri.file('/garde/sop');
      sound.brokenScheme = 'http'; // mode avion
      await open('S');
      expect(sound.loaded, [('/garde/sop', Duration.zero)]);
      expect(now().playing, isTrue);
      // Cette voix n'est pas gardée : elle a besoin d'Internet.
      await player.chooseVoice('A');
      await settle();
      expect(sound.loaded.last.$1, file('alto'));
      expect(now().failed, isTrue);
      await player.chooseVoice('S');
      await settle();
      expect(now().playing, isTrue);
    });

    test('fichier gardé illisible : Internet prend le relais', () async {
      kept['sop'] = Uri.file('/garde/sop');
      sound.brokenScheme = 'file';
      await open('S');
      expect(sound.loaded.map((l) => l.$1), ['/garde/sop', file('sop')]);
      expect(now().failed, isFalse);
      expect(now().playing, isTrue);
    });

    test(
      'fichier effacé pendant l’écoute : Internet, au même endroit',
      () async {
        kept['sop'] = Uri.file('/garde/sop');
        await open('S');
        sound.advanceTo(const Duration(seconds: 50));
        sound.cut();
        await settle();
        expect(sound.loaded.last, (file('sop'), const Duration(seconds: 50)));
        expect(now().playing, isTrue);
        // Internet coupe aussi : on s'arrête là, sans aller-retour sans fin.
        sound.cut();
        await settle();
        expect(sound.loaded, hasLength(2));
        expect(now().failed, isTrue);
        await player.retry();
        await settle();
        expect(now().playing, isTrue);
      },
    );

    test('en pause, un changement de source ne lance pas le son', () async {
      await open('S');
      await player.toggle();
      await settle();
      kept['sop'] = Uri.file('/garde/sop');
      sound.cut();
      await settle();
      expect(sound.loaded.last.$1, '/garde/sop');
      expect(now().playing, isFalse);
      expect(now().failed, isFalse);
    });

    test('déconnexion : seul un fichier gardé s’arrête', () async {
      await open('S');
      await player.closeKept();
      expect(now().playing, isTrue);
      kept['alto'] = Uri.file('/garde/alto');
      await player.chooseVoice('A');
      await settle();
      await player.closeKept();
      expect(box.read(playerProvider), null);
      expect(sound.playing, isFalse);
    });

    test('deux voix touchées vite : seule la dernière joue', () async {
      sound.slow = true;
      final first = player.open(work, version, version.find('AUDIO', 'S')!);
      await settle();
      final second = player.chooseVoice('A');
      await settle();
      sound.waiting.last.complete();
      await second;
      await settle();
      sound.waiting.first.completeError(Exception('interrompu'));
      await first;
      expect(now().audio.voice, 'A');
      expect(now().failed, isFalse);
      expect(now().playing, isTrue);
    });
  });

  testWidgets('de la fiche au lecteur, puis au petit lecteur', (tester) async {
    final sound = FakeSound();
    final fake = FakeServer({
      'GET works/changes/': (_) => (200, changes([json])),
      'GET categories/': (_) => (200, <Object>[]),
    });
    await startApp(
      tester,
      fake,
      MemoryStore({'intro_seen': '1'}),
      sound: sound,
    );
    await tester.tap(find.text('Grâce infinie'));
    await tester.pumpAndSettle();
    // Il n'y a que l'audio : toucher le nom suffit.
    await tester.tap(find.text('Soprano'));
    await tester.pumpAndSettle();
    expect(find.text('Soprano · Arrangement original'), findsOneWidget);
    // Seules les voix qui existent sont proposées.
    expect(find.text('Ténor'), findsNothing);
    expect(find.byTooltip('Pause'), findsOneWidget);

    sound.advanceTo(const Duration(seconds: 45));
    await tester.pumpAndSettle();
    expect(find.text('0:45'), findsOneWidget);
    await tester.tap(find.byTooltip('Avancer de 10 secondes'));
    await tester.pumpAndSettle();
    expect(find.text('0:55'), findsOneWidget);
    await tester.drag(find.byType(Slider), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(sound.position, Duration.zero);

    await tester.tap(find.text('Alto'));
    await tester.pumpAndSettle();
    expect(sound.loaded.last.$1, file('alto'));

    await tester.tap(find.byTooltip('Réduire le lecteur'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    expect(find.text('Alto · Arrangement original'), findsOneWidget);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pumpAndSettle();
    expect(sound.playing, isFalse);
    await tester.tap(find.byTooltip('Fermer le lecteur'));
    await tester.pumpAndSettle();
    expect(find.text('Alto · Arrangement original'), findsNothing);
  });

  testWidgets('on retrouve partout le chant en cours', (tester) async {
    final sound = FakeSound();
    final fake = FakeServer({
      'GET works/changes/': (_) => (
        200,
        changes([
          for (var i = 10; i < 26; i++)
            {
              ...song(resources: [resource('s$i', 'AUDIO', voice: 'S')]),
              'id': 'w$i',
              'title': 'Chant $i',
            },
        ]),
      ),
      'GET categories/': (_) => (200, <Object>[]),
    });
    await startApp(
      tester,
      fake,
      MemoryStore({'intro_seen': '1'}),
      sound: sound,
    );
    Future<void> tap(Finder what) async {
      await tester.tap(what);
      await tester.pumpAndSettle();
    }

    Finder on(Type page, String text) =>
        find.descendant(of: find.byType(page), matching: find.text(text));
    String title() =>
        tester.widget<SongPage>(find.byType(SongPage)).id.substring(1);
    await tap(find.text('Bibliothèque'));
    await tap(on(LibraryPage, 'Chant 10'));
    expect(find.text('En lecture'), findsNothing);
    await tap(find.text('Soprano'));
    expect(find.byTooltip('Télécharger'), findsOneWidget);
    await capture(tester, 'lecteur-boutons');
    await tap(find.byTooltip('Réduire le lecteur'));
    expect(title(), '10');
    expect(find.text('En lecture'), findsOneWidget);
    await capture(tester, 'fiche-en-lecture');

    // La lecture avance de plusieurs chants : la page dessous la suit.
    await tap(find.text('Soprano · Arrangement original'));
    for (var i = 0; i < 11; i++) {
      sound.finish();
      await tester.pumpAndSettle();
    }
    await tap(find.byTooltip('Réduire le lecteur'));
    expect(title(), '21');
    expect(find.byType(SongPage), findsOneWidget);
    await tap(find.text('Soprano · Arrangement original'));
    sound.finish();
    await tester.pumpAndSettle();
    // Toucher le titre fait pareil.
    await tap(on(PlayerPage, 'Chant 22'));
    expect(title(), '22');
    expect(find.byType(PlayerPage), findsNothing);

    // Et la liste se place sur lui, sans changer d'onglet.
    await tap(find.byTooltip('Retour'));
    expect(on(LibraryPage, 'Chant 22').hitTestable(), findsOneWidget);
    expect(on(LibraryPage, 'En lecture').hitTestable(), findsOneWidget);
    await capture(tester, 'liste-en-lecture');
    await tap(find.byTooltip('Pause'));
    expect(on(LibraryPage, 'En pause'), findsOneWidget);

    // Depuis la page d'un autre chant ou la liste, on arrive aussi sur lui ;
    // « Retour » ramène là où l'on était.
    await tap(on(LibraryPage, 'Chant 23'));
    await tap(find.text('Soprano · Arrangement original'));
    await tap(find.byTooltip('Réduire le lecteur'));
    expect(title(), '22');
    await tap(find.byTooltip('Retour'));
    expect(title(), '23');
    await tap(find.byTooltip('Retour'));
    await tap(find.text('Soprano · Arrangement original'));
    await tap(find.byTooltip('Réduire le lecteur'));
    expect(title(), '22');
    await tap(find.byTooltip('Fermer le lecteur'));
    await tap(find.byTooltip('Retour'));
    expect(find.text('En pause'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chant suivant, précédent, et enchaînement', (tester) async {
    Map<String, dynamic> other(String id, String title, List<Object> all) => {
      ...song(resources: all.cast()),
      'id': id,
      'title': title,
    };
    final sound = FakeSound();
    final fake = FakeServer({
      'GET works/changes/': (_) => (
        200,
        changes([
          other('a', 'Un', [resource('a-sop', 'AUDIO', voice: 'S')]),
          other('b', 'Deux', [resource('b-text', 'LYRICS', text: 'La')]),
          other('c', 'Trois', [
            resource('c-full', 'AUDIO'),
            resource('c-sop', 'AUDIO', voice: 'S'),
          ]),
          other('d', 'Quatre', [resource('d-full', 'AUDIO')]),
        ]),
      ),
      'GET categories/': (_) => (200, <Object>[]),
    });
    final device = FakeDevice();
    await startApp(
      tester,
      fake,
      MemoryStore({'intro_seen': '1'}),
      sound: sound,
      device: device,
    );
    final titles = {'Un': 'a-sop', 'Trois': 'c-sop', 'Quatre': 'd-full'};
    // L'ordre est celui de l'écran.
    final shown = titles.keys.toList()
      ..sort(
        (x, y) => tester
            .getTopLeft(find.text(x))
            .dy
            .compareTo(tester.getTopLeft(find.text(y)).dy),
      );
    await tester.tap(find.text(shown.first));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip(
        shown.first == 'Quatre' ? 'Écouter Complet' : 'Écouter Soprano',
      ),
    );
    await tester.pumpAndSettle();
    String last() => sound.loaded.last.$1.split('/')[4].split('-').first;
    String id(int place) => titles[shown[place]]!.split('-').first;

    // Le chant sans audio est sauté.
    sound.finish();
    await tester.pumpAndSettle();
    expect(last(), id(1));
    expect(sound.playing, isTrue);
    await capture(tester, 'lecteur');
    await tester.tap(find.byTooltip('Chant suivant'));
    await tester.pumpAndSettle();
    expect(last(), id(2));

    // Dernier chant : on repart du premier, puis on recule jusqu'au dernier.
    sound.finish();
    await tester.pumpAndSettle();
    expect(last(), id(0));
    expect(sound.playing, isTrue);
    await tester.tap(find.byTooltip('Chant précédent'));
    await tester.pumpAndSettle();
    expect(last(), id(2));
    final count = sound.loaded.length;

    // En boucle : le même chant recommence, sans être chargé de nouveau.
    await tester.tap(find.text('Répéter'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      sound.advanceTo(const Duration(seconds: 200));
      sound.finish();
      await tester.pumpAndSettle();
      expect(sound.loaded, hasLength(count));
      expect(sound.position, Duration.zero);
      expect(sound.playing, isTrue);
      expect(find.byTooltip('Pause'), findsOneWidget);
    }
    await tester.tap(find.text('Dans l’ordre'));
    await tester.pumpAndSettle();

    // Loin du début, « précédent » reprend le chant ; au début, il recule.
    sound.advanceTo(const Duration(seconds: 40));
    await tester.tap(find.byTooltip('Chant précédent'));
    await tester.pumpAndSettle();
    expect(sound.position, Duration.zero);
    expect(sound.loaded, hasLength(count));
    await tester.tap(find.byTooltip('Chant précédent'));
    await tester.pumpAndSettle();
    expect(last(), id(1));

    // Sans Internet, rien n'est gardé : la fin du chant n'essaie rien.
    device.changes.add(Network.none);
    await tester.pumpAndSettle();
    final before = sound.loaded.length;
    sound.finish();
    await tester.pumpAndSettle();
    expect(sound.loaded, hasLength(before));
    expect(tester.takeException(), isNull);
  });

  for (final (name, size, scale) in [
    ('grands caractères', const Size(320, 640), 1.6),
    ('téléphone couché', const Size(568, 320), 1.0),
  ]) {
    testWidgets('$name : le lecteur ne déborde pas', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final fake = FakeServer({
        'GET works/changes/': (_) => (200, changes([json])),
        'GET categories/': (_) => (200, <Object>[]),
      });
      final sound = FakeSound();
      await startApp(
        tester,
        fake,
        MemoryStore({'intro_seen': '1'}),
        size: size,
        sound: sound,
      );
      await tester.ensureVisible(find.text('Grâce infinie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grâce infinie'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Écouter Soprano'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Écouter Soprano'));
      await tester.pumpAndSettle();
      sound.cut();
      await tester.pumpAndSettle();
      expect(find.text('Réessayer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('les pages ne s’empilent pas en plusieurs exemplaires', (
    tester,
  ) async {
    final server = FakeServer({
      'GET works/changes/': (_) => (200, changes([json])),
      'GET categories/': (_) => (200, <Object>[]),
    });
    await startApp(tester, server, MemoryStore({'intro_seen': '1'}));
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    BuildContext here() => tester.element(find.byType(Scaffold).last);
    Future<void> open(String path) async {
      openPage(here(), path);
      await tester.pumpAndSettle();
    }

    int stacked() => router.routerDelegate.currentConfiguration.matches.length;
    await open('/song/w1');
    // Deux appuis rapides sur le même bouton.
    final context = here();
    openPage(context, '/player');
    openPage(context, '/player');
    await tester.pumpAndSettle();
    expect(stacked(), 3);
    for (var i = 0; i < 3; i++) {
      await open('/song/w1/lyrics/v1');
      expect(stacked(), 4);
      await open('/player');
      expect(stacked(), 3);
    }
    await open('/song/w1');
    expect(stacked(), 2);
    expect(find.byType(SongPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('voix divisées : fiche et lecteur sur un petit téléphone', (
    tester,
  ) async {
    final divided = song(
      resources: [
        for (final code in ['S1', 'S2', 'A'])
          resource(code, 'AUDIO', voice: code),
      ],
    );
    final sound = FakeSound();
    await startApp(
      tester,
      FakeServer({
        'GET works/changes/': (_) => (200, changes([divided])),
        'GET categories/': (_) => (200, <Object>[]),
      }),
      MemoryStore({'intro_seen': '1'}),
      sound: sound,
    );
    await tester.tap(find.text('Grâce infinie'));
    await tester.pumpAndSettle();
    expect(find.text('Soprano'), findsNothing);
    await tester.tap(find.byTooltip('Écouter Soprano 1'));
    await tester.pumpAndSettle();
    if (find.byType(PlayerPage).evaluate().isEmpty) {
      GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/player');
      await tester.pumpAndSettle();
    }
    expect(find.text('Soprano 1 · Arrangement original'), findsWidgets);
    await tester.tap(find.text('Soprano 2').last);
    await tester.pumpAndSettle();
    expect(sound.loaded.last.$1, file('S2'));
    expect(tester.takeException(), isNull);
  });
}
