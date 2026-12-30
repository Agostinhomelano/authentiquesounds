import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/core/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Faux serveur qui garde vraiment les changements d'un chant.
class Backend extends FakeServer {
  Backend({this.role = 'ADMIN', this.work = true, this.resources}) : super({}) {
    routes.addAll({
      'GET works/changes/': (request) {
        final seq =
            1 + sent.length + paths.where((p) => p.contains('DELETE')).length;
        final known = request.url.queryParameters['since'] == '$seq';
        return (
          200,
          changes(
            [if (!known && !gone) sheet],
            seq: seq,
            removed: [if (!known && gone) 'w1'],
          ),
        );
      },
      'GET categories/': (_) => (
        200,
        [
          {'id': 'c1', 'label': 'Louanges', 'position': 1, 'is_hidden': false},
          {'id': 'c2', 'label': 'Cantiques', 'position': 2, 'is_hidden': false},
        ],
      ),
      'GET voices/': (_) => (
        200,
        [
          for (final (code, label, position, parent) in [
            ('S', 'Soprano', 10, null),
            ('S1', 'Soprano 1', 11, 'S'),
            ('A', 'Alto', 20, null),
          ])
            {
              'code': code,
              'label': label,
              'position': position,
              'parent': parent,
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
          'work': work,
          'resources': resources ?? ['r1', 'r2'],
        },
      ),
      'PATCH works/w1/edit/': (request) {
        final json = jsonDecode(request.body) as Map<String, dynamic>;
        sent.add(json);
        sheet = {...sheet, ...json}..['category'] = 'Louanges';
        return (200, null);
      },
      'DELETE works/w1/edit/': (_) {
        gone = true;
        return (204, null);
      },
      'PATCH resources/r1/': (request) {
        sent.add(jsonDecode(request.body) as Map<String, dynamic>);
        sheet = song(
          resources: [
            resource('r1', 'AUDIO', voice: 'S1'),
            resource('r2', 'LYRICS', text: 'Ta grâce'),
          ],
        );
        return (200, null);
      },
      'DELETE resources/r1/': (_) {
        sheet = song(resources: [resource('r2', 'LYRICS', text: 'Ta grâce')]);
        return (204, null);
      },
      'PUT resources/r1/files/': (request) {
        final body = utf8.decode(request.bodyBytes, allowMalformed: true);
        uploads.add(body);
        return body.contains('DISTINCT')
            ? (200, null)
            : (
                409,
                {
                  'code': 'similar_found',
                  'detail': 'Un contenu proche existe déjà.',
                  'matches': [
                    {'title': 'Pene na yo', 'resource': 'r7'},
                  ],
                },
              );
      },
    });
  }

  final String role;
  final bool work;
  final List<String>? resources;
  var sheet = song();
  var gone = false;
  final sent = <Map<String, dynamic>>[];
  final uploads = <String>[];
}

void main() {
  setUpAll(loadFonts);

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> openSong(
    WidgetTester tester,
    Backend server, {
    FakeDevice? device,
  }) async {
    await startApp(
      tester,
      server,
      MemoryStore({'refresh_token': 'r'}),
      device: device,
    );
    await tap(tester, find.text('Grâce infinie').first);
  }

  final menu = find.byTooltip('Options du chant');

  Future<void> openEdit(
    WidgetTester tester,
    Backend server, {
    FakeDevice? device,
  }) async {
    await openSong(tester, server, device: device);
    await tap(tester, menu);
    await tap(tester, find.text('Modifier le chant'));
  }

  testWidgets('un choriste ne voit pas les options', (tester) async {
    final server = Backend(role: 'CHORISTE');
    await openSong(tester, server);
    expect(menu, findsNothing);
    expect(server.paths, isNot(contains('GET works/w1/edit/')));
  });

  testWidgets('un dirigeant sans droit sur ce chant non plus', (tester) async {
    await openSong(
      tester,
      Backend(role: 'DIRIGEANT', work: false, resources: []),
    );
    expect(menu, findsNothing);
  });

  testWidgets('un dirigeant ne change que ses contenus', (tester) async {
    await openSong(
      tester,
      Backend(role: 'DIRIGEANT', work: false, resources: ['r1']),
    );
    await tap(tester, menu);
    expect(find.text('Supprimer le chant'), findsNothing);
    await tap(tester, find.text('Modifier le chant'));
    expect(find.text('Titre'), findsNothing);
    expect(find.text('Alto'), findsOneWidget);
    expect(find.text('Paroles'), findsNothing);
  });

  testWidgets('la fiche se corrige, et seul le changement part', (
    tester,
  ) async {
    final server = Backend();
    await openSong(tester, server);
    await tap(tester, menu);
    await capture(tester, 'chant-options');
    await tap(tester, find.text('Modifier le chant'));
    await capture(tester, 'chant-modifier');
    await tester.enterText(find.byType(TextField).first, '');
    await tap(tester, find.text('Enregistrer'));
    expect(find.text('À remplir.'), findsOneWidget);
    expect(server.sent, isEmpty);

    await tester.enterText(find.byType(TextField).first, 'Grâce sans fin');
    await tap(tester, find.text('Cantiques'));
    await tap(tester, find.text('Louanges'));
    server.offline = true;
    await tap(tester, find.text('Enregistrer'));
    expect(find.textContaining('Pas de connexion'), findsWidgets);
    server.offline = false;
    await tap(tester, find.text('Enregistrer'));
    expect(server.sent, [
      {'title': 'Grâce sans fin', 'category': 'c1'},
    ]);
    expect(find.text('Chant modifié.'), findsOneWidget);
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('Grâce sans fin'), findsWidgets);
  });

  testWidgets('une voix se corrige après « Valider »', (tester) async {
    final server = Backend();
    await openEdit(tester, server);
    await tap(tester, find.text('Alto'));
    AppButton valid() =>
        tester.widget(find.widgetWithText(AppButton, 'Valider'));
    expect(valid().onPressed, isNull);
    await tap(tester, find.text('Voix'));
    await tap(tester, find.text('Soprano 1'));
    expect(server.sent, isEmpty);
    await tap(tester, find.text('Valider'));
    expect(server.sent, [
      {'voice': 'S1'},
    ]);
    expect(find.text('Soprano 1'), findsOneWidget);
    expect(find.text('Alto'), findsNothing);
  });

  testWidgets('un fichier se remplace, avec une question s’il sert ailleurs', (
    tester,
  ) async {
    final folder = temporaryFolder();
    // À part : l'application vide son dossier des fichiers inconnus.
    final kept = Directory('${folder.path}/kept')..createSync();
    final file = File('${folder.path}/0')..writeAsStringSync('nouveau son');
    final server = Backend();
    final device = FakeDevice(kept)
      ..chosen = [(path: file.path, name: 'nkolo.mp3', size: 60 * 1024 * 1024)];
    await openEdit(tester, server, device: device);
    await tap(tester, find.text('Alto'));
    await tap(tester, find.text('Remplacer le fichier'));
    await tap(tester, find.text('Chercher une vidéo ou un autre fichier'));
    expect(device.picks, ['audio/* video/* false']);
    expect(find.textContaining('Fichier trop lourd : 50 Mo'), findsOneWidget);
    expect(
      tester
          .widget<AppButton>(find.widgetWithText(AppButton, 'Valider'))
          .onPressed,
      isNull,
    );

    device.chosen = [(path: file.path, name: 'nkolo.mp3', size: 4800000)];
    await tap(tester, find.text('Choisir un autre fichier'));
    await tap(tester, find.text('Chercher une vidéo ou un autre fichier'));
    expect(find.text('nkolo.mp3 · 4:00 · 4,8 Mo'), findsOneWidget);
    await capture(tester, 'contenu-remplacer');
    expect(server.uploads, isEmpty);

    final question = find.text('Il est déjà utilisé pour « Pene na yo ».');
    await press(tester, 'Valider', question);
    expect(question, findsOneWidget);
    await press(tester, 'Annuler');
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(server.uploads, hasLength(1));
    file.renameSync('${file.path}.loin');
    final gone = find.text(
      'Ce fichier n’est plus disponible. Choisis-le à nouveau.',
    );
    await press(tester, 'Valider', gone);
    expect(gone, findsOneWidget);
    File('${file.path}.loin').renameSync(file.path);
    await press(tester, 'Valider', question);
    await press(tester, 'Utiliser quand même', find.text('Contenu modifié.'));
    expect(find.text('Contenu modifié.'), findsOneWidget);
    expect(server.uploads.last, contains('nouveau son'));
    expect(server.uploads.last, contains('filename="nkolo.mp3"'));
  });

  testWidgets('un contenu se supprime après confirmation', (tester) async {
    final server = Backend();
    await openEdit(tester, server);
    await tap(tester, find.text('Alto'));
    await tap(tester, find.text('Supprimer'));
    expect(find.text('Supprimer l’audio Alto ?'), findsOneWidget);
    await tap(tester, find.text('Garder'));
    expect(server.paths, isNot(contains('DELETE resources/r1/')));
    await tap(tester, find.text('Supprimer'));
    await tap(tester, find.text('Supprimer').last);
    expect(server.paths, contains('DELETE resources/r1/'));
    expect(find.text('Alto'), findsNothing);
    expect(find.text('Paroles'), findsOneWidget);
  });

  testWidgets('le chant se supprime et quitte la bibliothèque', (tester) async {
    final server = Backend();
    await openSong(tester, server);
    await tap(tester, menu);
    await tap(tester, find.text('Supprimer le chant'));
    expect(find.text('Supprimer « Grâce infinie » ?'), findsOneWidget);
    await capture(tester, 'chant-supprimer');
    server.offline = true;
    await tap(tester, find.text('Supprimer'));
    expect(find.textContaining('Pas de connexion'), findsWidgets);
    expect(menu, findsOneWidget);
    server.offline = false;
    await tap(tester, menu);
    await tap(tester, find.text('Supprimer le chant'));
    await tap(tester, find.text('Supprimer'));
    expect(find.text('Que chantons-nous ?'), findsOneWidget);
    expect(find.text('Grâce infinie'), findsNothing);
  });

  testWidgets('l’accueil porte le logo et le nom', (tester) async {
    await openSong(tester, Backend());
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('Authentic Sounds'), findsOneWidget);
    expect(find.byType(AppLogo), findsWidgets);
    await capture(tester, 'accueil-logo');
    await tap(tester, find.text('Bibliothèque'));
    await capture(tester, 'bibliotheque-logo');
  });
}
