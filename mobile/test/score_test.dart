import 'dart:io';
import 'dart:typed_data';

import 'package:authentic_sounds/features/library/score_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  testWidgets('partition : ouvrir le PDF, puis tourner les pages', (
    tester,
  ) async {
    final pdf = Uint8List.fromList('%PDF-1.4 essai'.codeUnits);
    final score = resource('score', 'SCORE');
    ((score['files'] as List).first as Map)
      ..['size'] = pdf.length
      ..['sha256'] = 'essai${DateTime.now().microsecondsSinceEpoch}';
    final folder = Directory.systemTemp.createTempSync('score');
    addTearDown(() => folder.deleteSync(recursive: true));
    final device = FakeDevice(folder);
    await startApp(
      tester,
      FakeServer({
        'GET works/changes/': (_) => (
          200,
          changes([
            song(resources: [score]),
          ]),
        ),
        'GET categories/': (_) => (200, <Object>[]),
        'GET resources/score/files/1/': (_) => (200, pdf),
      }),
      MemoryStore({'intro_seen': '1'}),
      device: device,
    );
    // De vrais fichiers sont lus : il faut laisser passer du vrai temps.
    Future<void> settle(bool Function() ready) async {
      for (var i = 0; i < 100 && !ready(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(ready(), isTrue);
    }

    await tester.tap(find.text('Grâce infinie'));
    await tester.pumpAndSettle();
    // Pas d'audio : seulement la partition.
    expect(find.byTooltip('Écouter Complet'), findsNothing);
    await tester.ensureVisible(find.byTooltip('Partition Complet'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partition Complet'));
    bool shows(String text) => find.text(text).evaluate().isNotEmpty;
    await settle(() => shows('Page 1 sur 3'));
    expect(find.byType(ScorePage), findsOneWidget);
    await settle(() => find.byType(Image).evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Page suivante'));
    await settle(() => shows('Page 2 sur 3'));
    expect(device.drawn.toSet(), containsAll([0, 1]));
    expect(tester.takeException(), isNull);
  });
}
