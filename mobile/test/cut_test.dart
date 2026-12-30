import 'dart:io';

import 'package:authentic_sounds/core/audio_cut.dart';
import 'package:authentic_sounds/core/widgets.dart';
import 'package:authentic_sounds/features/library/cut_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';
import 'publish_test.dart' show Backend;

Duration _s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  setUpAll(loadFonts);

  test('les passages qui se touchent n’en font qu’un', () {
    var cut = Cut(_s(10), _s(100));
    cut = cut.without((from: _s(50), to: _s(60)));
    cut = cut.without((from: _s(20), to: _s(30)));
    expect(cut.kept, <Span>[
      (from: _s(10), to: _s(20)),
      (from: _s(30), to: _s(50)),
      (from: _s(60), to: _s(100)),
    ]);
    expect(cut.length, _s(70));
    cut = cut.without((from: _s(28), to: _s(52)));
    expect(cut.removed, <Span>[(from: _s(20), to: _s(60))]);
    // Le début a dépassé un passage, la fin en coupe un autre.
    cut = Cut(_s(30), _s(80), [...cut.removed, (from: _s(70), to: _s(90))]);
    expect(cut.kept, <Span>[(from: _s(60), to: _s(70))]);
  });

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// Ouvre l'ajout d'un audio, et choisit ce fichier.
  Future<(FakeSound, FakeTools, String)> choose(
    WidgetTester tester,
    String name, {
    bool video = false,
    int size = 3000000,
  }) async {
    final folder = temporaryFolder();
    final path = '${folder.path}/0';
    File(path).writeAsStringSync('son');
    final (sound, tools) = (FakeSound(), FakeTools(video: video));
    await startApp(
      tester,
      Backend(),
      MemoryStore({'refresh_token': 'r'}),
      device: FakeDevice(Directory('${folder.path}/kept')..createSync())
        ..chosen = [(path: path, name: name, size: size)],
      preview: sound,
      tools: tools,
    );
    await tap(tester, find.text('Bibliothèque'));
    await tap(tester, find.byTooltip('Ajouter un chant'));
    await tester.enterText(find.byType(TextField).first, 'Nzambe malamu');
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('Ajouter un audio'));
    await tap(tester, find.text('Choisir un audio'));
    await tap(tester, find.text('Chercher une vidéo ou un autre fichier'));
    return (sound, tools, path);
  }

  AppButton valid(WidgetTester tester) =>
      tester.widget(find.widgetWithText(AppButton, 'Valider').last);

  testWidgets('couper le début, la fin et un passage, puis reprendre', (
    tester,
  ) async {
    final (sound, tools, path) = await choose(tester, 'culte.mp3');
    expect(find.text('culte.mp3 · 4:00 · 3 Mo'), findsOneWidget);
    await capture(tester, 'coupe-choix');
    await tap(tester, find.text('Couper'));
    expect(sound.loaded.single.$2, Duration.zero);

    // La poignée du début, puis le réglage fin.
    final band = tester.getRect(
      find.byWidgetPredicate((w) => w is CustomPaint && w.size.height == 72),
    );
    Offset at(num seconds) =>
        Offset(band.left + band.width * seconds / 240, band.center.dy);
    await tester.dragFrom(at(0), at(24) - at(0));
    await tester.pumpAndSettle();
    expect(find.text('Durée gardée : 4:00 sur 4:00'), findsNothing);
    await tap(tester, find.byTooltip('Début plus tard'));
    await tap(tester, find.byTooltip('Fin plus tôt'));

    // Un passage gênant, de 60 à 70 secondes.
    sound.playing = false;
    await tester.tapAt(at(60));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Retirer un passage à partir d’ici'));
    expect(valid(tester).onPressed, isNull);
    await tap(tester, find.text('Retirer jusqu’ici'));
    expect(
      find.text('Avance jusqu’à la fin du passage à retirer.'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('+5 s'));
    await tap(tester, find.text('+5 s'));
    await tap(tester, find.text('+5 s'));
    expect(find.textContaining('Avance jusqu’à la fin du'), findsNothing);
    await capture(tester, 'coupe-marquer');
    await tap(tester, find.text('Retirer jusqu’ici'));
    expect(find.text('Passage retiré 1'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, 600));
    await tester.pumpAndSettle();
    await capture(tester, 'coupe-passage');

    // L'écoute saute ce qui est retiré, et s'arrête à la fin gardée.
    await tap(tester, find.byTooltip('Écouter le résultat'));
    sound.advanceTo(_s(61));
    await tester.pump(const Duration(milliseconds: 50));
    expect(sound.position.inMilliseconds, closeTo(70000, 1000));
    sound.advanceTo(_s(239.8));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(sound.playing, isFalse);

    await tap(tester, find.text('Valider').last);
    final [first, second] = tools.cuts.single;
    expect(first.from.inMilliseconds, inInclusiveRange(15000, 26000));
    expect(first.to.inMilliseconds, closeTo(60000, 1000));
    expect(second.from - first.to, _s(10));
    expect(second.to, _s(239.5));
    expect(File(path).readAsStringSync(), 'son');
    expect(find.text('Modifier la coupe'), findsOneWidget);

    // La coupe se reprend, et se quitte sans rien perdre par erreur.
    await tap(tester, find.text('Modifier la coupe'));
    expect(find.text('Passage retiré 1'), findsOneWidget);
    await tap(tester, find.text('Remettre'));
    expect(find.text('Passage retiré 1'), findsNothing);
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('Quitter sans valider ?'), findsOneWidget);
    await tap(tester, find.text('Quitter'));
    expect(tools.cuts, hasLength(1));

    await tap(tester, find.text('Valider'));
    expect(find.textContaining('culte.mp3 · '), findsOneWidget);
  });

  testWidgets('d’une vidéo, seul le son part', (tester) async {
    final (_, tools, path) = await choose(
      tester,
      'culte.mp4',
      video: true,
      size: 900 * 1024 * 1024,
    );
    expect(find.textContaining('culte.m4a · 4:00'), findsOneWidget);
    expect(find.text('Seul le son de la vidéo est gardé.'), findsOneWidget);
    await capture(tester, 'coupe-video');
    expect(tools.cuts.single.single, (from: Duration.zero, to: _s(240)));
    expect(File(path).existsSync(), isFalse);
    expect(valid(tester).onPressed, isNotNull);
  });

  testWidgets('un audio trop lourd se coupe avant de partir', (tester) async {
    await choose(tester, 'culte.wav', size: 60 * 1024 * 1024);
    expect(find.textContaining('Coupe-le pour l’alléger'), findsOneWidget);
    expect(valid(tester).onPressed, isNull);
    await tap(tester, find.text('Couper'));
    await tap(tester, find.byTooltip('Fin plus tôt'));
    await tap(tester, find.text('Valider').last);
    expect(find.textContaining('Coupe-le'), findsNothing);
    expect(valid(tester).onPressed, isNotNull);
  });
}
