import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:authentic_sounds/core/api.dart';
import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/features/update/update.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

final apk = Uint8List.fromList(List.generate(5000, (i) => i % 251));

Map<String, dynamic> release({int build = 3, String? sha}) => {
  'version': '0.$build.0',
  'build': build,
  'size': apk.length,
  'sha256': sha ?? '${sha256.convert(apk)}',
  'notes': 'Les playlists arrivent.',
  'url': '/api/v1/app/file/',
};

void main() {
  setUpAll(loadFonts);

  late Directory folder;
  late FakeDevice device;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('update');
    device = FakeDevice(folder);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  group('contrôleur', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Object? latest;
    late List<String?> ranges;
    int? cutAt;

    ProviderContainer open() {
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('latest/')) {
          return latest == null
              ? http.StreamedResponse(Stream.value(utf8.encode('{}')), 404)
              : http.StreamedResponse(
                  Stream.value(utf8.encode(jsonEncode(latest))),
                  200,
                );
        }
        final range = request.headers['Range'];
        ranges.add(range);
        final from = range == null
            ? 0
            : int.parse(RegExp(r'\d+').stringMatch(range)!);
        final end = cutAt ?? apk.length;
        cutAt = null;
        return http.StreamedResponse(
          Stream.value(apk.sublist(from, end)),
          range == null ? 200 : 206,
          headers: {
            'etag': '"${(latest! as Map)['sha256']}"',
            'content-range': 'bytes $from-${apk.length - 1}/${apk.length}',
          },
        );
      });
      final box = ProviderContainer(
        overrides: [
          deviceProvider.overrideWithValue(device),
          httpClientProvider.overrideWithValue(client),
          secretStoreProvider.overrideWithValue(MemoryStore({})),
        ],
      );
      addTearDown(box.dispose);
      return box;
    }

    setUp(() {
      ranges = [];
      cutAt = null;
      latest = release();
    });

    test('coupée, elle reprend où elle en était, puis s’installe', () async {
      final box = open();
      final update = box.read(updateProvider.notifier);
      await update.check();
      expect(box.read(updateProvider).release!.version, '0.3.0');
      expect(ranges, isEmpty); // rien sans l'accord de l'usager
      cutAt = 2000;
      await update.install();
      expect(box.read(updateProvider).problem, contains('Connexion coupée'));
      expect(box.read(updateProvider).received, 2000);
      expect(device.installs, isEmpty);
      await update.install();
      expect(ranges, [null, 'bytes=2000-']);
      expect(File(device.installs.single).readAsBytesSync(), apk);
      expect(box.read(updateProvider).arrived, isTrue);
      // Installation refusée, puis application rouverte : rien à retélécharger.
      final again = open();
      await again.read(updateProvider.notifier).check();
      expect(again.read(updateProvider).arrived, isTrue);
      await again.read(updateProvider.notifier).install();
      expect(ranges, hasLength(2));
      expect(device.installs, hasLength(2));
      // Une fois installée, le fichier s'en va.
      latest = release(build: 2);
      await again.read(updateProvider.notifier).check();
      expect(again.read(updateProvider).release, isNull);
      expect(await (await device.updates()).list().isEmpty, isTrue);
    });

    test('un fichier différent de l’annonce n’est jamais installé', () async {
      latest = release(sha: 'f' * 64);
      final box = open();
      final update = box.read(updateProvider.notifier);
      await update.check();
      await update.install();
      expect(box.read(updateProvider).problem, contains('abîmé'));
      expect(box.read(updateProvider).received, 0);
      expect(device.installs, isEmpty);
    });

    test('pas assez de place, ou rien de publié', () async {
      device.free = apk.length * 2;
      final box = open();
      final update = box.read(updateProvider.notifier);
      await update.check();
      await update.install();
      expect(box.read(updateProvider).problem, contains('place'));
      expect(ranges, isEmpty);
      latest = null;
      await update.check();
      expect(box.read(updateProvider).release, isNull);
    });
  });

  testWidgets('écrans : annonce, version et vérification', (tester) async {
    Object? latest;
    final server = FakeServer({
      'GET works/changes/': (_) => (200, changes([song()])),
      'GET categories/': (_) => (200, <Object>[]),
      'GET app/latest/': (_) =>
          latest == null ? (404, {'detail': 'x'}) : (200, latest),
    });
    // De vrais dossiers sont lus : il faut laisser passer du vrai temps.
    Future<void> settle() async {
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await startApp(
      tester,
      server,
      MemoryStore({
        'intro_seen': '1',
        'refresh_token': 'r',
        'member': jsonEncode(member()),
      }),
      size: const Size(320, 640),
      device: device,
    );
    await settle();
    expect(find.textContaining('Nouvelle version'), findsNothing);
    latest = {...release(), 'size': 24600000};
    await tester.tap(find.text('Profil'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Paramètres'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paramètres'));
    await tester.pumpAndSettle();
    expect(find.text('Version 0.2.0'), findsOneWidget);
    await tester.ensureVisible(find.text('Chercher une mise à jour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chercher une mise à jour'));
    await settle();
    expect(find.text('Une nouvelle version est disponible.'), findsOneWidget);
    expect(find.text('Nouvelle version 0.3.0'), findsWidgets);
    expect(find.text('Mettre à jour · 24,6 Mo'), findsWidgets);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    if (const bool.fromEnvironment('CAPTURES')) {
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      tester.view.physicalSize = const Size(360, 740);
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tester.runAsync(() async {
        final layer =
            tester.binding.renderViews.single.debugLayer! as OffsetLayer;
        final image = await layer.toImage(
          Offset.zero & tester.view.physicalSize,
        );
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('build/captures/mise-a-jour.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
    expect(tester.takeException(), isNull);
  });
}
