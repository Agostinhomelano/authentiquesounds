import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/core/device.dart';
import 'package:authentic_sounds/core/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Faux serveur qui reçoit les contenus et compose le chant.
class Backend extends FakeServer {
  Backend({this.role = 'DIRIGEANT'}) : super({}) {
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
      'GET me/': (_) => (200, member({'role': role})),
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
    return (201, {'id': 'x', 'work': work});
  }

  final String role;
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
    Backend server,
  ) async {
    final folder = temporaryFolder();
    final device = FakeDevice(Directory('${folder.path}/kept')..createSync());
    await startApp(
      tester,
      server,
      MemoryStore({'refresh_token': 'r'}),
      device: device,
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

  AppButton button(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(AppButton, label));

  testWidgets('un choriste ne peut pas ajouter', (tester) async {
    await open(tester, Backend(role: 'CHORISTE'));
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
    // « Complet » est déjà pris : la voix est à choisir.
    await tap(tester, find.text('Ajouter un audio'));
    await tap(tester, find.text('Choisir un audio'));
    expect(button(tester, 'Valider').onPressed, isNull);
    await tap(tester, find.text('Voix'));
    expect(find.text('Complet'), findsNothing);
    await tap(tester, find.text('Alto'));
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
    await press(tester, 'Publier', find.text('Réessayer'));
    expect(find.textContaining('Pas de connexion'), findsWidgets);
    expect(server.received, hasLength(1));
    // Le second contenu est refusé : seul lui repart ensuite.
    server.refusals.addAll([null, (500, null)]);
    await press(tester, 'Réessayer', find.text('Envoyé'));
    await tester.pumpAndSettle();
    expect(find.text('Envoyé'), findsOneWidget);
    await press(tester, 'Réessayer', find.text('Chant publié.'));
    expect(server.received, hasLength(2));
    expect(
      [for (final t in server.tries) t['kind']],
      ['AUDIO', 'AUDIO', 'LYRICS', 'LYRICS'],
    );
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
    expect(find.text('Alto'), findsNothing);
    await tap(tester, find.text('Soprano'));
    await tap(tester, find.text('Choisir un audio'));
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
    expect(find.textContaining('Pas de connexion'), findsWidgets);
    server.offline = false;
    await tap(tester, find.text('Continuer'));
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
