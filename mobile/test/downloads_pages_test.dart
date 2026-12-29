import 'dart:convert';

import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/features/downloads/downloads.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

void main() {
  setUpAll(loadFonts);

  Map<String, dynamic> audio(String id, {String? voice}) {
    final json = resource(id, 'AUDIO', voice: voice);
    ((json['files'] as List).first as Map<String, dynamic>)['size'] = 4800000;
    return json;
  }

  final works = [
    song(
      resources: [
        audio('full'),
        audio('sop', voice: 'S'),
        audio('alto', voice: 'A'),
        resource('score', 'SCORE'),
      ],
    ),
    song(
      id: 'w2',
      title: 'Chantez au Seigneur',
      resources: [audio('b', voice: 'B')],
    ),
    song(
      id: 'w3',
      title: 'Source de vie',
      resources: [audio('c', voice: 'A')],
    ),
  ];

  late FakeDevice device;
  late FakeDownloads downloads;

  Future<void> start(
    WidgetTester tester,
    List<Download> items, {
    Blocked? blocked,
    bool account = true,
    String role = 'DIRIGEANT',
    Size size = const Size(360, 740),
  }) async {
    device = FakeDevice();
    downloads = FakeDownloads(DownloadQueue(items: items, blocked: blocked));
    await startApp(
      tester,
      FakeServer({
        'GET works/changes/': (_) => (200, changes(works)),
        'GET categories/': (_) => (200, <Object>[]),
        'GET me/': (_) => (200, member({'role': role})),
        'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      }),
      MemoryStore({
        'intro_seen': '1',
        if (account) ...{
          'refresh_token': 'r',
          'member': jsonEncode(member({'role': role})),
        },
      }),
      size: size,
      device: device,
      downloads: downloads,
    );
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target.last);
    await tester.pumpAndSettle();
    await tester.tap(target.last);
    await tester.pumpAndSettle();
  }

  /// CAPTURES=1 garde une image de l'écran dans build/captures.
  testWidgets('fiche : une voix, puis toutes, avec leur taille', (
    tester,
  ) async {
    await start(tester, []);
    await tap(tester, find.text('Grâce infinie'));
    await capture(tester, 'fiche');
    // Une seule partition pour tout le chœur : chaque voix y mène.
    expect(find.textContaining('partition commune'), findsNWidgets(2));
    await tap(tester, find.text('Télécharger'));
    expect(find.text('4,8 Mo'), findsNWidgets(3));
    await capture(tester, 'choix');
    await tap(tester, find.byTooltip('Télécharger Soprano'));
    await tap(tester, find.textContaining('Tout télécharger · 14,4 Mo'));
    await tap(tester, find.byTooltip('Télécharger Partition'));
    expect(downloads.orders, [
      'add sop',
      'add full,sop,alto,score',
      'add score',
    ]);

    downloads.show(
      DownloadQueue(
        items: [
          download('full', DownloadStatus.done),
          download('sop', DownloadStatus.waiting, received: 3100000),
          download('alto', DownloadStatus.failed, problem: 'Fichier abîmé'),
        ],
        blocked: Blocked.wifi,
      ),
    );
    await tester.pumpAndSettle();
    await capture(tester, 'choix-en-cours');
    expect(find.text('En attente du Wi-Fi · 3,1 sur 4,8 Mo'), findsOneWidget);
    expect(find.text('Fichier abîmé'), findsOneWidget);
    await tap(tester, find.byTooltip('Mettre en pause : Soprano'));
    await tap(tester, find.byTooltip('Réessayer : Alto'));
    await tap(tester, find.byTooltip('Annuler Alto'));
    await tap(tester, find.byTooltip('Effacer Complet'));
    await tap(tester, find.text('Garder'));
    await tap(tester, find.byTooltip('Effacer Complet'));
    await tap(tester, find.text('Effacer'));
    expect(downloads.orders.skip(3), [
      'pause sop',
      'resume alto',
      'remove alto',
      'remove full',
    ]);
    await tap(tester, find.text('Modifier ce réglage'));
    expect(find.text('Wi-Fi uniquement'), findsOneWidget);
  });

  testWidgets('un refus s’affiche dans le choix des voix', (tester) async {
    await start(tester, []);
    downloads.refusal = 'Espace insuffisant.';
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Télécharger'));
    await tap(tester, find.byTooltip('Télécharger Alto'));
    expect(find.text('Espace insuffisant.'), findsOneWidget);
  });

  final mixed = [
    download('full', DownloadStatus.done),
    download('sop', DownloadStatus.done),
    download('b', DownloadStatus.waiting, work: 'w2', received: 3100000),
    download(
      'c',
      DownloadStatus.failed,
      work: 'w3',
      problem: 'Fichier abîmé pendant le transfert',
    ),
  ];

  testWidgets('page Téléchargements, hors ligne', (tester) async {
    await start(tester, mixed, role: 'CHORISTE', blocked: Blocked.offline);
    expect(find.text('Tu n’es plus connecté.'), findsNothing);
    await tap(tester, find.text('Bibliothèque'));
    // Une coupure d'un instant ne dit rien.
    device.changes.add(Network.none);
    await tester.pump(const Duration(seconds: 1));
    device.changes.add(Network.mobile);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Tu n’es plus connecté.'), findsNothing);
    device.changes.add(Network.none);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Tu n’es plus connecté.'), findsOneWidget);
    await capture(tester, 'plus-connecte');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Tu n’es plus connecté.'), findsNothing);
    await capture(tester, 'bibliotheque');
    await tap(tester, find.byTooltip('Téléchargements'));
    await capture(tester, 'telechargements');
    expect(find.text('2 fichiers · 9,6 Mo'), findsOneWidget);
    expect(find.text('12,7 Mo utilisés'), findsOneWidget);
    expect(
      find.text('En attente de connexion · 3,1 sur 4,8 Mo'),
      findsOneWidget,
    );
    await tap(tester, find.byTooltip('Mettre en pause : Chantez au Seigneur'));
    await tap(tester, find.byTooltip('Réessayer : Source de vie'));
    await tap(tester, find.text('Tout supprimer'));
    await tap(tester, find.text('Effacer'));
    expect(downloads.orders, ['pause b', 'resume c', 'removeAll']);
    await tap(
      tester,
      find.byTooltip('Disponible hors ligne : gérer Grâce infinie'),
    );
    expect(find.byTooltip('Effacer Soprano'), findsOneWidget);
    await tester.tapAt(const Offset(10, 60));
    await tester.pumpAndSettle();
    device.changes.add(Network.wifi);
    await tester.pumpAndSettle();
    expect(find.text('Tu n’es plus connecté.'), findsNothing);
  });

  testWidgets('téléchargé : un signe dans les listes et sur la fiche', (
    tester,
  ) async {
    await start(tester, [
      download('b', DownloadStatus.done, work: 'w2'),
      download('full', DownloadStatus.done),
    ]);
    expect(find.text('Téléchargé'), findsOneWidget);
    expect(find.text('En partie téléchargé'), findsOneWidget);
    await capture(tester, 'accueil-telecharges');
    await tap(tester, find.text('Chantez au Seigneur'));
    // Le bouton, et la voix.
    expect(find.text('Téléchargé'), findsOneWidget);
    expect(find.text('Audio téléchargé'), findsOneWidget);
    await capture(tester, 'fiche-telechargee');
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Grâce infinie'));
    expect(find.text('1 sur 4 téléchargés'), findsOneWidget);
    await capture(tester, 'fiche-en-partie');
  });

  testWidgets('paramètres : Wi-Fi et espace', (tester) async {
    await start(tester, []);
    await openMenu(tester, 'Paramètres');
    await capture(tester, 'parametres');
    // Au départ, les données mobiles servent aussi.
    expect(find.text('Wi-Fi et données mobiles autorisés'), findsOneWidget);
    await tap(tester, find.byType(Switch));
    expect(
      find.text('Les données mobiles ne sont pas utilisées'),
      findsOneWidget,
    );
    await tap(tester, find.text('2 Go'));
    await tap(tester, find.text('5 Go'));
    expect(find.text('5 Go'), findsOneWidget);
  });

  testWidgets('sans compte : on propose la connexion, rien n’est montré', (
    tester,
  ) async {
    await start(tester, mixed, account: false);
    device.changes.add(Network.none);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Tu n’es plus connecté.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Bibliothèque'));
    await tap(tester, find.byTooltip('Téléchargements'));
    expect(find.text('Disponibles'), findsNothing);
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Grâce infinie'));
    expect(find.textContaining('hors ligne'), findsNothing);
    await tap(tester, find.text('Télécharger'));
    expect(find.text('Connecte-toi pour télécharger.'), findsOneWidget);
    expect(find.text('Mot de passe'), findsOneWidget);
  });

  for (final (name, size, scale) in [
    ('grands caractères', const Size(320, 640), 1.6),
    ('téléphone couché', const Size(568, 320), 1.0),
  ]) {
    testWidgets('$name : rien ne déborde', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await start(
        tester,
        mixed,
        role: 'CHORISTE',
        blocked: Blocked.offline,
        size: size,
      );
      device.changes.add(Network.none);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Bibliothèque'));
      await tap(tester, find.byTooltip('Téléchargements'));
      await capture(
        tester,
        'telechargements-${scale == 1 ? 'couche' : 'gros'}',
      );
      await tap(tester, find.byTooltip('Paramètres'));
      await tap(tester, find.byTooltip('Retour'));
      await tap(
        tester,
        find.byTooltip('Disponible hors ligne : gérer Grâce infinie'),
      );
      await capture(tester, 'choix-${scale == 1 ? 'couche' : 'gros'}');
      expect(tester.takeException(), isNull);
    });
  }
}
