import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/core/loading.dart';
import 'package:authentic_sounds/core/memory.dart';
import 'package:authentic_sounds/features/library/score_page.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  test('la mémoire oublie le plus ancien, jamais le dernier', () {
    final gone = <String>[];
    final memory = RecentMemory(100);
    for (final (name, size) in [('a', 60), ('b', 30), ('c', 40), ('d', 500)]) {
      memory.keep(size, () => gone.add(name));
    }
    expect(gone, ['a', 'b', 'c']);
  });

  for (final role in ['DIRIGEANT', 'CHORISTE', null]) {
    testWidgets(
      'partition : ouvrir, tourner, enregistrer (${role ?? 'visiteur'})',
      (tester) async {
        final pdf = Uint8List.fromList(
          '%PDF-1.4 ${DateTime.now().microsecondsSinceEpoch}'.codeUnits,
        );
        final score = resource('score', 'SCORE');
        ((score['files'] as List).first as Map)
          ..['size'] = pdf.length
          ..['sha256'] = '${sha256.convert(pdf)}';
        final folder = Directory.systemTemp.createTempSync('score');
        addTearDown(() => folder.deleteSync(recursive: true));
        final device = FakeDevice(folder)..changes.add(Network.mobile);
        final server = FakeServer({
          'GET works/changes/': (_) => (
            200,
            changes([
              song(resources: [score]),
            ]),
          ),
          'GET categories/': (_) => (200, <Object>[]),
          'GET me/': (_) => (200, member({'role': role})),
          'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
          'GET resources/score/files/1/': (_) => (200, pdf),
        });
        await startApp(
          tester,
          server,
          MemoryStore({
            'intro_seen': '1',
            if (role != null) ...{
              'refresh_token': 'r',
              'member': jsonEncode(member({'role': role})),
            },
          }),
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
        if (role != 'DIRIGEANT') {
          // Réservée aux dirigeants : ni proposée, ni ouverte par son adresse.
          expect(find.textContaining('artition'), findsNothing);
          expect(find.byTooltip('Partition Complet'), findsNothing);
          final page = tester.element(find.text('Grâce infinie').last);
          GoRouter.of(page).push('/song/w1/score/score');
          await tester.pumpAndSettle();
          expect(
            find.text('Cette partition n’est plus disponible.'),
            findsOneWidget,
          );
          GoRouter.of(page).go('/search');
          await tester.pumpAndSettle();
          expect(find.text('Audio'), findsWidgets);
          expect(find.text('Partition'), findsNothing);
          expect(server.paths.where((path) => path.contains('files')), isEmpty);
          expect(tester.takeException(), isNull);
          return;
        }
        // Pas d'audio : seulement la partition.
        expect(find.byTooltip('Écouter Complet'), findsNothing);
        await tester.ensureVisible(find.byTooltip('Partition Complet'));
        await tester.pumpAndSettle();
        // Il n'y a que la partition : toucher le nom suffit.
        await tester.tap(find.text('Complet'));
        bool shows(String text) => find.text(text).evaluate().isNotEmpty;
        await settle(() => shows('1 / 3'));
        expect(find.byType(ScorePage), findsOneWidget);
        await settle(() => find.byType(Image).evaluate().isNotEmpty);
        // Une page haute : l'écran n'en montre qu'une à la fois.
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await settle(() => shows('2 / 3'));
        expect(device.drawn.toSet(), containsAll([0, 1]));
        // Les pages voisines se préparent, et remonter ne redessine rien.
        await settle(() => device.drawn.toSet().length == 3);
        await tester.drag(find.byType(ListView), const Offset(0, -900));
        await settle(() => shows('3 / 3'));
        for (final offset in [1500.0, -500.0]) {
          await tester.drag(find.byType(ListView), Offset(0, offset));
          await tester.pump();
          expect(find.byType(SoundLoader), findsNothing);
        }
        await settle(() => shows('2 / 3'));
        expect(device.drawn.length, 3);
        // Deux doigts agrandissent, puis deux touches remettent la page entière.
        double wide() => tester.getSize(find.byType(ListView)).width;
        final center = tester.getCenter(find.byType(SingleChildScrollView));
        final one = await tester.startGesture(center - const Offset(20, 0));
        final two = await tester.startGesture(center + const Offset(20, 0));
        await one.moveBy(const Offset(-20, 0));
        await two.moveBy(const Offset(20, 0));
        await tester.pump();
        expect(wide(), closeTo(720, 1));
        await one.up();
        await two.up();
        await tester.pump(const Duration(seconds: 1));
        expect(shows('2 / 3'), isTrue);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 500));
        expect(wide(), 360);
        await tester.tap(find.text('Télécharger la partition'));
        await settle(() => device.saved.isNotEmpty);
        expect(device.saved, ['Grâce infinie - partition.pdf application/pdf']);
        await settle(() => shows('Téléchargée'));
        expect(find.textContaining('Partition enregistrée'), findsOneWidget);
        // Elle était déjà ouverte : rien n'est demandé deux fois au serveur.
        expect(server.paths.where((path) => path.contains('files')), [
          'GET resources/score/files/1/',
        ]);
        if (const bool.fromEnvironment('CAPTURES')) {
          await tester.runAsync(() async {
            final layer =
                tester.binding.renderViews.single.debugLayer! as OffsetLayer;
            final image = await layer.toImage(
              Offset.zero & tester.view.physicalSize,
            );
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            File('build/captures/partition.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(bytes!.buffer.asUint8List());
          });
        }
        await tester.tap(find.byTooltip('Retour'));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(shows('Partition téléchargée'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
