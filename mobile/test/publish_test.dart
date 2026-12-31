import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/core/widgets.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Faux serveur qui reçoit les contenus et compose le chant.
class Backend extends FakeServer {
  Backend({this.role = 'DIRIGEANT', this.id = 'u1'}) : super({}) {
    routes.addAll({
      'GET works/changes/': (request) {
        final seq = 1 + received.length;
        final known = request.url.queryParameters['since'] == '$seq';
        return (200, changes(known ? [] : songs, seq: seq));
      },
      'GET categories/': (_) => (
        200,
        [
          {'id': 'c1', 'label': 'Louanges', 'position': 1, 'is_hidden': false},
        ],
      ),
      'GET voices/': (_) => (
        200,
        [
          for (final (code, label, position) in [
            ('S', 'Soprano', 10),
            ('A', 'Alto', 20),
          ])
            {
              'code': code,
              'label': label,
              'position': position,
              'parent': null,
            },
        ],
      ),
      'GET me/': (_) => (
        200,
        {
          ...member({'role': role}),
          'id': id,
        },
      ),
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'GET lists/': (_) => (200, <Object>[]),
      'GET lyrics/mine/': (_) =>
          (200, {'copies': <Object>[], 'editable': <String>[]}),
      'GET works/w1/edit/': (_) => (
        200,
        {
          'work': true,
          'resources': ['r1', 'r2'],
        },
      ),
      'GET contributions/similar/': (_) => (200, similar),
      'POST contributions/': _receive,
    });
  }

  Reply _receive(http.Request request) {
    final body = utf8.decode(request.bodyBytes, allowMalformed: true);
    final fields = {
      for (final match in RegExp(
        r'name="([^"]+)"\r\n\r\n([\s\S]*?)\r\n--',
      ).allMatches(body.replaceAll(RegExp(r'content-t.*\r\n'), '')))
        match[1]!: match[2]!,
    };
    tries.add(fields);
    if (refusals.isNotEmpty) {
      if (refusals.removeAt(0) case final refusal?) return refusal;
    }
    final key = request.headers['Idempotency-Key']!;
    final work = fields['work'] ?? 'w9';
    final label = fields['version_label'];
    final version = fields['version'] ?? (label == null ? 'v1' : 'v-$label');
    if (!received.containsKey(key)) {
      received[key] = {...fields, 'body': body};
      if (work == 'w9') {
        songs.removeWhere((song) => song['id'] == 'w9');
        songs.add(
          song(
            id: 'w9',
            title: 'Nzambe malamu',
            resources: [
              for (final (index, sent) in received.values.indexed)
                resource(
                  'n$index',
                  sent['kind']!,
                  voice: sent['voice'],
                  text: sent['text'] ?? '',
                ),
            ],
          ),
        );
      }
      if (lostAnswers-- > 0) throw http.ClientException('réseau coupé');
    }
    return (
      201,
      {
        'id': 'x',
        'work': work,
        'resource': {'version': version},
      },
    );
  }

  final String role;
  final String id;
  final songs = [song()];
  List<Map<String, dynamic>> similar = [];

  /// Tout ce qui est arrivé, puis ce qui a été gardé, par clé.
  final tries = <Map<String, String>>[];
  final received = <String, Map<String, String>>{};
  final refusals = <Reply?>[];

  /// Le contenu arrive, mais la réponse se perd.
  var lostAnswers = 0;
}

void main() {
  setUpAll(loadFonts);

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<(FakeDevice, PickedFile Function(String, [int]))> open(
    WidgetTester tester,
    Backend server, {
    FakeSound? preview,
    Directory? disk,
  }) async {
    final folder = disk ?? temporaryFolder();
    final device = FakeDevice(Directory('${folder.path}/kept')..createSync());
    await startApp(
      tester,
      server,
      MemoryStore({
        'refresh_token': 'r',
        'intro_seen': '1',
        'member': jsonEncode({
          ...member({'role': server.role}),
          'id': server.id,
        }),
      }),
      memory: disk == null
          ? null
          : NativeDatabase(File('${folder.path}/app.sqlite')),
      device: device,
      preview: preview,
    );
    PickedFile file(String name, [int size = 3000000]) {
      final file = File('${folder.path}/$name')
        ..writeAsBytesSync(
          name.endsWith('.jpg') ? tallPage : utf8.encode('contenu $name'),
        );
      return (path: file.path, name: name, size: size);
    }

    return (device, file);
  }

  final plus = find.byTooltip('Ajouter un chant');

  Future<void> start(WidgetTester tester) async {
    await tap(tester, find.text('Bibliothèque'));
    await tap(tester, plus);
  }

  Future<void> name(WidgetTester tester, [String text = 'Nzambe malamu']) =>
      tester.enterText(find.byType(TextField).first, text);

  Future<void> addAudio(WidgetTester tester, {String? voice}) async {
    await tap(tester, find.text('Ajouter un audio'));
    if (voice != null) {
      await tap(tester, find.text('Voix'));
      await tap(tester, find.text(voice).last);
    }
    await tap(tester, find.text('Choisir un audio'));
    await tap(tester, find.text('Chercher une vidéo ou un autre fichier'));
    await tap(tester, find.text('Valider'));
  }

  Future<void> addLyrics(WidgetTester tester) async {
    await tap(tester, find.text('Ajouter des paroles'));
    await tester.enterText(
      find.byType(TextField).at(0),
      'Nzambe malamu\nNa yo',
    );
    await tester.enterText(find.byType(TextField).at(1), 'Lingala');
    await tester.enterText(find.byType(TextField).at(2), 'Dieu est bon');
    await tester.enterText(find.byType(TextField).at(3), 'Français');
    await tap(tester, find.text('Valider'));
  }

  /// Laisse passer la mise à jour de chaque minute, dans le vrai temps, jusqu'à
  /// ce que ce soit fait.
  Future<void> network(
    WidgetTester tester,
    bool Function() done, {
    int rounds = 200,
  }) async {
    await tester.pump(const Duration(seconds: 61));
    await tester.runAsync(() async {
      for (var i = 0; i < rounds && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 20));
      }
      // Ce qui s'enregistre encore finit aussi dans le vrai temps.
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pump(const Duration(seconds: 1));
  }

  AppButton button(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(AppButton, label));

  testWidgets('un choriste ne peut pas ajouter', (tester) async {
    await open(tester, Backend(role: 'CHORISTE'));
    await tap(tester, find.text('Grâce infinie').first);
    expect(find.text('Ajouter une autre version'), findsNothing);
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Bibliothèque'));
    expect(plus, findsNothing);
    expect(find.byTooltip('Téléchargements'), findsOneWidget);
  });

  testWidgets('un chant entier : audio par voix, partition et paroles', (
    tester,
  ) async {
    final server = Backend();
    final (device, file) = await open(tester, server);
    await start(tester);
    await capture(tester, 'ajout-chant');
    await tap(tester, find.text('Continuer'));
    expect(find.text('À remplir.'), findsOneWidget);
    await name(tester);
    await tester.enterText(find.byType(TextField).at(1), 'Mbuyi');
    await tap(tester, find.text('Aucune'));
    await tap(tester, find.text('Louanges'));
    await tap(tester, find.text('Continuer'));
    expect(button(tester, 'Continuer').onPressed, isNull);

    device.chosen = [file('tous.mp3')];
    await addAudio(tester);
    expect(find.text('tous.mp3 · 3 Mo'), findsOneWidget);
    device.chosen = [file('alto.mp3')];
    // « Complet » est déjà pris, « Alto » non : même version.
    await tap(tester, find.text('Ajouter un audio'));
    expect(find.text('Version 2 (nouvelle)'), findsOneWidget);
    await tap(tester, find.text('Choisir un audio'));
    await tap(tester, find.text('Chercher une vidéo ou un autre fichier'));
    await tap(tester, find.text('Voix'));
    await tap(tester, find.text('Alto'));
    expect(find.text('Arrangement original'), findsOneWidget);
    await tap(tester, find.text('Valider'));

    await tap(tester, find.text('Ajouter une partition'));
    device.chosen = [file('gros.jpg', 11 * 1024 * 1024)];
    await tap(tester, find.text('Choisir un PDF ou des photos'));
    expect(find.text('Fichier trop lourd : 10 Mo maximum.'), findsOneWidget);
    device.chosen = [file('page1.jpg'), file('page2.jpg')];
    await tap(tester, find.text('Choisir un PDF ou des photos'));
    device.chosen = [file('page3.pdf')];
    await tap(tester, find.text('Ajouter des pages'));
    // Les petites images se lisent dans le vrai temps.
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await capture(tester, 'ajout-partition');
    await tap(tester, find.byTooltip('Retirer page2.jpg'));
    await tap(tester, find.text('Valider'));
    expect(find.text('2 fichiers · 6 Mo'), findsOneWidget);
    await addLyrics(tester);
    expect(find.text('Ajouter des paroles'), findsNothing);
    await capture(tester, 'ajout-contenus');
    expect(server.tries, isEmpty);

    await tap(tester, find.text('Continuer'));
    expect(find.text('Taille à envoyer : 12 Mo'), findsOneWidget);
    expect(button(tester, 'Publier').onPressed, isNull);
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await capture(tester, 'ajout-verifier');
    await press(tester, 'Publier', find.text('Chant publié.'));
    await tester.pumpAndSettle();

    final sent = server.received.values.toList();
    expect(
      [for (final s in sent) s['kind']],
      ['AUDIO', 'AUDIO', 'SCORE', 'LYRICS'],
    );
    expect(sent[0]['title'], 'Nzambe malamu');
    expect(sent[0]['author'], 'Mbuyi');
    expect(sent[0]['category'], 'c1');
    expect(sent[0]['rights'], 'true');
    expect(sent[0]['voice'], isNull);
    expect(sent[1]['work'], 'w9');
    expect(sent[1]['title'], isNull);
    expect(sent[1]['voice'], 'A');
    final score = sent[2]['body']!;
    expect(
      score.indexOf('filename="page1.jpg"'),
      lessThan(score.indexOf('filename="page3.pdf"')),
    );
    expect(sent[3]['language'], 'Lingala');
    expect(sent[3]['translation'], 'Dieu est bon');
    expect(sent[3]['translation_language'], contains('Fran'));
    // La page du nouveau chant remplace le formulaire.
    expect(find.text('Voix et ressources'), findsOneWidget);
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('Nzambe malamu'), findsOneWidget);
  });

  testWidgets('une réponse perdue ne crée pas de doublon', (tester) async {
    final server = Backend()..lostAnswers = 1;
    final (device, file) = await open(tester, server);
    await start(tester);
    await name(tester);
    await tap(tester, find.text('Continuer'));
    device.chosen = [file('tous.mp3')];
    await addAudio(tester);
    await addLyrics(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    // Arrivé, mais le téléphone ne le sait pas : il garde tout.
    await press(tester, 'Publier', find.textContaining('Enregistré.'));
    expect(server.received, hasLength(1));
    // Le second contenu est refusé un instant : seul lui repart ensuite.
    server.refusals.addAll([null, (500, null)]);
    await network(tester, () => server.tries.length == 3);
    expect(find.text('1 ajout en attente d’envoi'), findsOneWidget);
    await network(tester, () => server.received.length == 2);
    expect(
      [for (final t in server.tries) t['kind']],
      ['AUDIO', 'AUDIO', 'LYRICS', 'LYRICS'],
    );
    await tester.pumpAndSettle();
    expect(find.text('1 ajout en attente d’envoi'), findsNothing);
    expect(find.text('Nzambe malamu'), findsOneWidget);
  });

  testWidgets('une panne du serveur laisse réessayer sur place', (
    tester,
  ) async {
    final server = Backend()..refusals.add((500, null));
    await open(tester, server);
    await start(tester);
    await name(tester);
    await tap(tester, find.text('Continuer'));
    await addLyrics(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.text('Réessayer'));
    expect(server.received, isEmpty);
    await press(tester, 'Réessayer', find.text('Chant publié.'));
    expect(server.received, hasLength(1));
  });

  testWidgets('sans réseau, le chant est gardé puis part tout seul', (
    tester,
  ) async {
    final disk = temporaryFolder();
    var server = Backend();
    var (device, file) = await open(tester, server, disk: disk);
    await start(tester);
    server.offline = true;
    await name(tester);
    await tap(tester, find.text('Continuer'));
    expect(find.textContaining('Pas de connexion'), findsNothing);
    device.chosen = [file('tous.mp3')];
    // La liste des voix aussi se passe de réseau.
    await addAudio(tester, voice: 'Ténor');
    await addLyrics(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.textContaining('Enregistré.'));
    await tester.pumpAndSettle();
    final waiting = Directory('${disk.path}/kept/waiting/u1');
    expect(waiting.listSync(), hasLength(1));
    expect(File('${disk.path}/tous.mp3').existsSync(), isFalse);
    await capture(tester, 'attente-bibliotheque');
    await tap(tester, find.text('1 ajout en attente d’envoi'));
    expect(find.text('Audio Ténor'), findsOneWidget);
    await capture(tester, 'attente-page');

    // Un autre compte sur le même téléphone n'en voit rien.
    await tester.pumpWidget(const SizedBox());
    server = Backend(id: 'u2');
    await open(tester, server, disk: disk);
    await tap(tester, find.text('Bibliothèque'));
    expect(find.textContaining('en attente'), findsNothing);
    expect(server.tries, isEmpty);

    // L'application est rouverte par son auteur, et le réseau est là.
    await tester.pumpWidget(const SizedBox());
    server = Backend();
    await tester.runAsync(() async {});
    await open(tester, server, disk: disk);
    await network(tester, () => server.received.length == 2);
    await tester.pumpAndSettle();
    final sent = server.received.values.toList();
    expect((sent[0]['title'], sent[0]['voice']), ('Nzambe malamu', 'T'));
    expect(sent[0]['body'], contains('contenu tous.mp3'));
    expect((sent[1]['work'], sent[1]['language']), ('w9', 'Lingala'));
    expect(waiting.listSync(), isEmpty);
    await tap(tester, find.text('Bibliothèque'));
    expect(find.text('Nzambe malamu'), findsOneWidget);
    expect(find.textContaining('en attente'), findsNothing);
  });

  testWidgets('un ajout en attente qui ressemble à un chant pose la question', (
    tester,
  ) async {
    final server = Backend();
    await open(tester, server);
    await start(tester);
    server.offline = true;
    // Ce titre est déjà sur le téléphone.
    await name(tester, 'Grâce infinie');
    await tap(tester, find.text('Continuer'));
    expect(find.text('Compléter « Grâce infinie »'), findsOneWidget);
    await tap(tester, find.text('C’est un autre chant'));
    await tap(tester, find.text('Valider'));
    await addLyrics(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.textContaining('Enregistré.'));
    server
      ..offline = false
      ..refusals.add((
        409,
        {
          'code': 'similar_found',
          'detail': 'Un contenu proche existe déjà.',
          'matches': [
            {'work': 'w2', 'title': 'Grâce infinie (2)', 'resource': null},
          ],
        },
      ));
    await network(tester, () => server.tries.isNotEmpty);
    expect(server.tries.single['distinct_from[0]'], 'w1');
    await tester.pumpAndSettle();
    // Rien ne repart tant que la personne n'a pas répondu.
    await network(tester, () => false, rounds: 5);
    expect(server.tries, hasLength(1));
    await tap(tester, find.text('1 ajout à vérifier'));
    await capture(tester, 'attente-question');
    await tap(tester, find.text('Répondre'));
    await tap(tester, find.text('C’est un autre chant'));
    await tap(tester, find.text('Valider'));
    await network(tester, () => server.received.isNotEmpty);
    expect(server.received.values.single['similar_choice'], 'DISTINCT');
    await tester.pumpAndSettle();
    expect(find.text('Tout est envoyé.'), findsOneWidget);
  });

  testWidgets('un ajout en attente se retire', (tester) async {
    final server = Backend();
    final disk = temporaryFolder();
    final (device, file) = await open(tester, server, disk: disk);
    await start(tester);
    server.offline = true;
    await name(tester);
    await tap(tester, find.text('Continuer'));
    device.chosen = [file('tous.mp3')];
    await addAudio(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.textContaining('Enregistré.'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('1 ajout en attente d’envoi'));
    await tap(tester, find.byTooltip('Retirer Nzambe malamu'));
    await tap(tester, find.text('Retirer'));
    expect(find.text('Tout est envoyé.'), findsOneWidget);
    expect(Directory('${disk.path}/kept/waiting/u1').listSync(), isEmpty);
    server.offline = false;
    await network(tester, () => false, rounds: 5);
    expect(server.tries, isEmpty);
  });

  testWidgets('un chant ressemblant se complète', (tester) async {
    final server = Backend()
      ..similar = [
        {'work': 'w1', 'title': 'Grâce infinie', 'score': 0.9},
      ];
    final (device, file) = await open(tester, server);
    await start(tester);
    await name(tester, 'Grace infini');
    await tap(tester, find.text('Continuer'));
    expect(button(tester, 'Valider').onPressed, isNull);
    await tap(tester, find.text('Compléter « Grâce infinie »'));
    await capture(tester, 'ajout-ressemblant');
    await tap(tester, find.text('Valider'));
    // Il a déjà des paroles et l'audio Alto.
    expect(find.text('Ajouter des paroles'), findsNothing);
    device.chosen = [file('sop.mp3')];
    await tap(tester, find.text('Ajouter un audio'));
    await tap(tester, find.text('Voix'));
    await tap(tester, find.text('Soprano'));
    await tap(tester, find.text('Choisir un audio'));
    await tap(tester, find.text('Chercher une vidéo ou un autre fichier'));
    await tap(tester, find.text('Valider'));
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.text('Chant publié.'));
    final [sent] = server.received.values.toList();
    expect((sent['work'], sent['version'], sent['voice']), ('w1', 'v1', 'S'));
    expect(sent['title'], isNull);
  });

  testWidgets('un autre chant, dont le fichier sert déjà ailleurs', (
    tester,
  ) async {
    final server = Backend()
      ..similar = [
        {'work': 'w1', 'title': 'Grâce infinie', 'score': 0.9},
      ]
      ..refusals.add((
        409,
        {
          'code': 'similar_found',
          'detail': 'Un contenu proche existe déjà.',
          'matches': [
            {'work': 'w2', 'title': 'Pene na yo', 'resource': 'r7'},
          ],
        },
      ));
    final (device, file) = await open(tester, server);
    await start(tester);
    await name(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('C’est un autre chant'));
    await tap(tester, find.text('Valider'));
    device.chosen = [file('tous.mp3')];
    await addAudio(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    final question = find.text('Il est déjà utilisé pour « Pene na yo ».');
    await press(tester, 'Publier', question);
    expect(server.tries.single['distinct_from[0]'], 'w1');
    expect(server.received, isEmpty);
    await press(tester, 'Utiliser quand même', find.text('Chant publié.'));
    expect(server.received.values.single['similar_choice'], 'DISTINCT');
  });

  testWidgets('plusieurs versions complètes, chacune avec sa partition', (
    tester,
  ) async {
    final server = Backend()..lostAnswers = 0;
    final (device, file) = await open(tester, server);
    await start(tester);
    await name(tester);
    await tap(tester, find.text('Continuer'));
    device.chosen = [file('concert.mp3')];
    await addAudio(tester);
    await addLyrics(tester);
    await tap(tester, find.text('Ajouter une autre version'));
    await tap(tester, find.text('Valider'));
    expect(find.text('À remplir.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'arrangement ORIGINAL');
    await tap(tester, find.text('Valider'));
    expect(find.text('Cette version existe déjà.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Version lente');
    await tap(tester, find.text('Valider'));
    expect(find.text('concert.mp3 · 3 Mo'), findsNothing);
    device.chosen = [file('lente.mp3')];
    await addAudio(tester);
    device.chosen = [file('lente.pdf')];
    await tap(tester, find.text('Ajouter une partition'));
    await tap(tester, find.text('Choisir un PDF ou des photos'));
    await tap(tester, find.text('Valider'));
    await capture(tester, 'versions-contenus');

    // Une version ajoutée par erreur se retire.
    await tap(tester, find.text('Ajouter une autre version'));
    await tester.enterText(find.byType(TextField).last, 'Erreur');
    await capture(tester, 'versions-nom');
    await tap(tester, find.text('Valider'));
    await tap(tester, find.text('Retirer cette version'));
    expect(find.text('Erreur'), findsNothing);

    await tap(tester, find.text('Continuer'));
    expect(find.text('Arrangement original'), findsOneWidget);
    expect(find.text('Version lente'), findsOneWidget);
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await capture(tester, 'versions-verifier');
    await press(tester, 'Publier', find.text('Chant publié.'));
    final sent = server.received.values.toList();
    expect(
      [for (final s in sent) (s['kind'], s['version_label'], s['version'])],
      [
        ('AUDIO', null, null),
        ('LYRICS', null, 'v1'),
        ('AUDIO', 'Version lente', null),
        ('SCORE', null, 'v-Version lente'),
      ],
    );
    expect(sent[2]['work'], 'w9');
  });

  testWidgets('les audios du téléphone : chercher, choisir, valider', (
    tester,
  ) async {
    final server = Backend();
    final sound = FakeSound();
    final (device, file) = await open(tester, server, preview: sound);
    PhoneAudio audio(String title, String name, [String details = '']) =>
        PhoneAudio(
          address: name,
          title: title,
          name: name,
          details: details,
          length: const Duration(minutes: 4),
          size: 3000000,
        );
    device
      ..allowed = false
      ..grants = false
      ..phone = [
        audio('Éternel est bon', 'eternel.mp3', 'Chorale Bethel'),
        audio('Répétition', 'rep.wav', 'Enregistrements'),
        audio('PTT-0012', 'PTT-0012.opus', 'WhatsApp'),
      ]
      ..chosen = [file('eternel.mp3')];
    await start(tester);
    await name(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('Ajouter un audio'));
    await tap(tester, find.text('Choisir un audio'));
    expect(find.text('Répétition'), findsNothing);
    await capture(tester, 'audios-acces');
    device.grants = true;
    await tap(tester, find.text('Autoriser'));
    expect(find.text('Format non accepté'), findsOneWidget);
    await tap(tester, find.text('PTT-0012'));
    expect(find.byTooltip('Écouter PTT-0012'), findsNothing);
    // Écouter ne choisit pas : on vérifie d'abord que c'est la bonne chanson.
    await tap(tester, find.byTooltip('Écouter Répétition'));
    expect(sound.playing, isTrue);
    await tap(tester, find.byTooltip('Arrêter Répétition'));
    expect(sound.playing, isFalse);
    await tap(tester, find.byTooltip('Écouter Éternel est bon'));
    expect(
      [for (final (path, _) in sound.loaded) path],
      ['rep.wav', 'eternel.mp3'],
    );
    sound.advanceTo(const Duration(seconds: 75));
    await tester.pumpAndSettle();
    expect(find.text('1:15'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(button(tester, 'Valider').onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, 'eternel bethel');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Répétition'), findsNothing);
    await tap(tester, find.text('Éternel est bon'));
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await capture(tester, 'audios-liste');
    await tap(tester, find.text('Valider'));
    expect(sound.playing, isFalse);
    expect(find.textContaining('eternel.mp3'), findsOneWidget);
  });

  testWidgets('la même voix autant de fois qu’on veut', (tester) async {
    final server = Backend();
    final (device, file) = await open(tester, server);
    await start(tester);
    await name(tester);
    await tap(tester, find.text('Continuer'));
    // Trois audios complets de suite : la version suivante est proposée.
    for (final audio in ['un.mp3', 'deux.mp3', 'trois.mp3']) {
      device.chosen = [file(audio)];
      await addAudio(tester);
      expect(find.text('$audio · 3 Mo'), findsOneWidget);
    }
    // Une autre voix : on choisit sa version.
    device.chosen = [file('alto.mp3')];
    await tap(tester, find.text('Ajouter un audio'));
    await tap(tester, find.text('Voix'));
    await tap(tester, find.text('Alto'));
    await tap(tester, find.text('Version').last);
    expect(find.text('Version 4 (nouvelle)'), findsOneWidget);
    await capture(tester, 'versions-choix');
    await tap(tester, find.text('Version 2').last);
    await tap(tester, find.text('Choisir un audio'));
    await tap(tester, find.text('Chercher une vidéo ou un autre fichier'));
    await capture(tester, 'versions-audio');
    await tap(tester, find.text('Valider'));
    expect(find.text('deux.mp3 · 3 Mo'), findsOneWidget);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.text('Chant publié.'));
    expect(
      [
        for (final s in server.received.values)
          (s['voice'], s['version_label'], s['version']),
      ],
      [
        (null, null, null),
        (null, 'Version 2', null),
        ('A', null, 'v-Version 2'),
        (null, 'Version 3', null),
      ],
    );
  });

  testWidgets('une version de plus à un chant connu', (tester) async {
    final server = Backend();
    final (device, file) = await open(tester, server);
    await tap(tester, find.text('Grâce infinie').first);
    await capture(tester, 'fiche-dirigeant');
    await tap(tester, find.text('Ajouter une autre version'));
    // Le nom est demandé tout de suite.
    expect(find.text('Nom de la version'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Concert');
    await tap(tester, find.text('Valider'));
    device.chosen = [file('concert.mp3')];
    await addAudio(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.text('Contenu ajouté.'));
    final [sent] = server.received.values.toList();
    expect(
      (sent['work'], sent['version'], sent['version_label'], sent['voice']),
      ('w1', null, 'Concert', null),
    );
  });

  testWidgets('un doute : un administrateur décidera', (tester) async {
    final server = Backend()
      ..similar = [
        {'work': 'w1', 'title': 'Grâce infinie', 'score': 0.9},
      ];
    final (device, file) = await open(tester, server);
    await start(tester);
    await name(tester, 'Grace infini');
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('Je ne suis pas sûr'));
    await capture(tester, 'ajout-doute');
    await tap(tester, find.text('Valider'));
    device.chosen = [file('tous.mp3')];
    await addAudio(tester);
    await addLyrics(tester);
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(
      tester,
      'Publier',
      find.text('Envoyé. Un administrateur va vérifier.'),
    );
    await tester.pumpAndSettle();
    final sent = server.received.values.toList();
    expect([for (final s in sent) s['similar_choice']], ['UNSURE', 'UNSURE']);
    expect((sent[0]['title'], sent[1]['work']), ('Grace infini', 'w9'));
    expect(plus, findsOneWidget);
  });

  testWidgets('ajouter une voix depuis « Modifier le chant »', (tester) async {
    final server = Backend();
    final (device, file) = await open(tester, server);
    await tap(tester, find.text('Grâce infinie').first);
    await tap(tester, find.byTooltip('Options du chant'));
    await tap(tester, find.text('Modifier le chant'));
    await tap(tester, find.text('Ajouter un contenu'));
    expect(find.text('Étape 1 sur 2 · Les contenus'), findsOneWidget);
    device.chosen = [file('sop.mp3')];
    await addAudio(tester, voice: 'Soprano');
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('J’ai le droit de partager ce chant'));
    await press(tester, 'Publier', find.text('Contenu ajouté.'));
    await tester.pumpAndSettle();
    expect(server.received.values.single['work'], 'w1');
    expect(find.text('Modifier le chant'), findsOneWidget);
  });

  testWidgets('quitter demande confirmation, et rien ne part', (tester) async {
    final server = Backend();
    await open(tester, server);
    await start(tester);
    await name(tester);
    server.offline = true;
    await tap(tester, find.text('Continuer'));
    server.offline = false;
    await addLyrics(tester);
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('Titre'), findsOneWidget);
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('Quitter sans publier ?'), findsOneWidget);
    await tap(tester, find.text('Quitter'));
    expect(plus, findsOneWidget);
    expect(server.tries, isEmpty);
  });
}
