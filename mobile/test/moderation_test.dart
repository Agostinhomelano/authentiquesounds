import 'dart:convert';

import 'package:authentic_sounds/core/loading.dart';
import 'package:authentic_sounds/core/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Map<String, dynamic> body(http.Request request) =>
    jsonDecode(request.body) as Map<String, dynamic>;

(int, Object?) page(List<Object> rows) =>
    (200, {'count': rows.length, 'next': null, 'results': rows});

void main() {
  setUpAll(loadFonts);

  late FakeServer server;
  late FakeSound sound;
  late String role;
  late List<Object> trash;
  late List<Object> reports;
  late List<Object> duplicates;
  late List<Object> decided;
  Reply? refusal;

  Map<String, dynamic> pending(String id) {
    final json = resource(id, 'AUDIO', voice: 'S');
    ((json['files'] as List).single as Map)['url'] =
        '/api/v1/resources/$id/files/1/?key=k';
    return json;
  }

  Map<String, dynamic> doubt({Map<String, dynamic>? matched}) => {
    'id': 'd1',
    'work': 'w9',
    'title': 'Grace infini',
    'resource': pending('r9'),
    'matched_work': 'w1',
    'matched_title': 'Grâce infinie',
    'matched_resource': matched,
    'matched_versions': [
      {'id': 'v1', 'label': 'Arrangement original'},
      {'id': 'v2', 'label': 'Version lente'},
    ],
    'score': .9,
    'reasons': ['Titre proche'],
    'created_at': '2026-12-28T10:00:00Z',
    'decision': 'PENDING',
    'decided_by': null,
    'decided_at': null,
  };

  setUp(() {
    role = 'ADMIN';
    refusal = null;
    sound = FakeSound();
    trash = [
      {
        'id': 't1',
        'work': 'w5',
        'title': 'Pene na yo',
        'resource': null,
        'kind': null,
        'voice_label': null,
        'version_label': null,
        'removed_by': 'Esther Kabongo',
        'created_at': '2026-12-28T10:00:00Z',
        'restored_at': null,
      },
      {
        'id': 't2',
        'work': 'w1',
        'title': 'Grâce infinie',
        'resource': 'r3',
        'kind': 'AUDIO',
        'voice_label': 'Basse',
        'version_label': 'Arrangement original',
        'removed_by': 'Jean Mukendi',
        'created_at': '2026-12-27T10:00:00Z',
        'restored_at': null,
      },
    ];
    reports = [
      {
        'id': 's1',
        'resource': 'r1',
        'work': 'w1',
        'title': 'Grâce infinie',
        'kind': 'AUDIO',
        'voice_label': 'Alto',
        'reporter': 'Jean Mukendi',
        'reason': 'Mauvaise voix',
        'created_at': '2026-12-28T10:00:00Z',
        'resolved_at': null,
      },
    ];
    duplicates = [doubt()];
    decided = [];
    server = FakeServer({
      'GET works/changes/': (_) => (200, changes([song()])),
      'GET categories/': (_) => (200, <Object>[]),
      'GET lists/': (_) => (200, <Object>[]),
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'GET me/': (_) => (200, member({'role': role})),
      'GET leader-requests/': (_) => page([]),
      'GET trash/': (_) => page(trash),
      'POST trash/t1/restore/': (_) {
        if (refusal case final refusal?) return refusal;
        trash.removeAt(0);
        return (200, <String, Object>{});
      },
      'GET reports/': (_) => page(reports),
      'POST reports/s1/resolve/': (_) {
        reports.clear();
        return (200, <String, Object>{});
      },
      'DELETE resources/r1/': (_) {
        reports.clear();
        return (204, null);
      },
      'POST resources/r1/report/': (_) => (201, <String, Object>{}),
      'POST resources/r2/report/': (_) => (201, <String, Object>{}),
      'GET duplicates/': (request) => page(
        request.url.queryParameters['decided'] == 'true' ? decided : duplicates,
      ),
      'POST duplicates/d1/decide/': (request) {
        decided.add({
          ...doubt(),
          'decision': body(request)['decision'],
          'decided_by': 'Esther Kabongo',
          'decided_at': DateTime.now().toUtc().toIso8601String(),
        });
        duplicates.clear();
        return (200, <String, Object>{});
      },
      'POST duplicates/d1/undo/': (_) {
        decided.clear();
        duplicates.add(doubt());
        return (200, <String, Object>{});
      },
      'DELETE resources/r9/': (_) {
        duplicates.clear();
        return (204, null);
      },
    });
  });

  Future<void> start(WidgetTester tester, {bool visitor = false}) => startApp(
    tester,
    server,
    MemoryStore({'intro_seen': '1', if (!visitor) 'refresh_token': 'r'}),
    sound: sound,
  );

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target.last);
    await tester.pumpAndSettle();
    await tester.tap(target.last);
    await tester.pumpAndSettle();
  }

  AppButton button(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(AppButton, label).last);

  http.Request last(String call) => server.calls.lastWhere(
    (r) => '${r.method} ${r.url.path.replaceFirst('/api/v1/', '')}' == call,
  );

  testWidgets('corbeille : refus expliqué, puis restauration', (tester) async {
    await start(tester);
    await openMenu(tester, 'Paramètres');
    await tap(tester, find.text('Corbeille'));
    expect(find.text('Audio Basse'), findsOneWidget);
    await capture(tester, 'corbeille');
    await tap(tester, find.text('Pene na yo'));
    await capture(tester, 'corbeille-restaurer');
    refusal = (409, {'detail': 'Cette voix a déjà un autre audio.'});
    await tap(tester, find.text('Restaurer'));
    expect(find.text('Cette voix a déjà un autre audio.'), findsOneWidget);
    refusal = null;
    await tap(tester, find.text('Restaurer'));
    expect(find.text('Restauré.'), findsOneWidget);
    expect(find.text('Pene na yo'), findsNothing);
    expect(find.text('Grâce infinie'), findsOneWidget);
  });

  testWidgets('un membre signale, rien ne part avant « Valider »', (
    tester,
  ) async {
    role = 'CHORISTE';
    await start(tester);
    expect(find.textContaining('à vérifier'), findsNothing);
    expect(server.paths, isNot(contains('GET reports/')));
    await tap(tester, find.text('Grâce infinie').first);
    await tap(tester, find.text('Signaler un problème'));
    expect(button(tester, 'Valider').onPressed, isNull);
    await tap(tester, find.text('Audio Alto'));
    await tap(tester, find.text('Mauvais son'));
    await tester.enterText(find.byType(EditableText).last, 'Après 2 minutes');
    await tester.pumpAndSettle();
    await capture(tester, 'signaler');
    // Un autre contenu n'a pas les mêmes problèmes.
    await tap(tester, find.text('Paroles').last);
    expect(find.text('Mauvais son'), findsNothing);
    expect(button(tester, 'Valider').onPressed, isNull);
    await tap(tester, find.text('Audio Alto'));
    await tap(tester, find.text('Mauvais son'));
    await tap(tester, find.text('Valider'));
    expect(
      body(last('POST resources/r1/report/'))['reason'],
      'Mauvais son : Après 2 minutes',
    );
    expect(find.text('Merci. Ton signalement est envoyé.'), findsOneWidget);
  });

  testWidgets('un visiteur se connecte pour signaler', (tester) async {
    await start(tester, visitor: true);
    await tap(tester, find.text('Grâce infinie').first);
    await tap(tester, find.text('Signaler un problème'));
    expect(find.text('Se connecter'), findsWidgets);
  });

  testWidgets('signalement : depuis l’accueil, retirer ou classer', (
    tester,
  ) async {
    await start(tester);
    await capture(tester, 'accueil-a-verifier');
    await tap(tester, find.text('1 signalement à vérifier'));
    await tap(tester, find.text('Grâce infinie'));
    expect(button(tester, 'Valider').onPressed, isNull);
    await tap(tester, find.text('Retirer ce contenu'));
    await capture(tester, 'signalement');
    expect(server.paths, isNot(contains('DELETE resources/r1/')));
    await tap(tester, find.text('C’est réglé'));
    await tap(tester, find.text('Valider'));
    expect(server.paths, contains('POST reports/s1/resolve/'));
    expect(server.paths, isNot(contains('DELETE resources/r1/')));
    expect(find.text('Aucun signalement à traiter.'), findsOneWidget);
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('1 signalement à vérifier'), findsNothing);
  });

  testWidgets('doublon : écouter, ranger, puis annuler', (tester) async {
    await start(tester);
    await tap(tester, find.text('1 doublon à vérifier'));
    await capture(tester, 'doublons');
    await tap(tester, find.text('Grace infini'));
    await tap(tester, find.text('Écouter'));
    expect(sound.loaded.single.$1, contains('resources/r9/files/1/'));
    expect(find.text('Pause'), findsOneWidget);
    await capture(tester, 'doublon');
    await tap(tester, find.text('Oui, c’est le même chant'));
    await tap(tester, find.text('Arrangement original'));
    await tap(tester, find.text('Version lente'));
    await capture(tester, 'doublon-choix');
    await tap(tester, find.text('Valider'));
    expect(body(last('POST duplicates/d1/decide/')), {
      'decision': 'ATTACHED',
      'version': 'v2',
    });
    expect(find.text('Aucun doublon à vérifier.'), findsOneWidget);
    await tap(tester, find.text('Décidés'));
    await tap(tester, find.text('Grace infini'));
    await capture(tester, 'doublon-annuler');
    await tap(tester, find.text('Annuler cette décision'));
    expect(find.text('Aucune décision.'), findsOneWidget);
    await tap(tester, find.text('À vérifier'));
    expect(find.text('Grace infini'), findsOneWidget);
  });

  testWidgets('doublon : une autre version a un nom ; une copie part', (
    tester,
  ) async {
    duplicates = [doubt(matched: resource('r1', 'AUDIO', voice: 'A'))];
    await start(tester);
    await tap(tester, find.text('1 doublon à vérifier'));
    await tap(tester, find.text('Grace infini'));
    expect(find.text('Écouter'), findsNWidgets(2));
    await tap(tester, find.text('Oui, mais une autre version'));
    await tap(tester, find.text('Valider'));
    expect(find.text('À remplir.'), findsOneWidget);
    expect(server.paths, isNot(contains('POST duplicates/d1/decide/')));
    await tap(tester, find.text('C’est une copie en trop'));
    await tap(tester, find.text('Valider'));
    expect(server.paths, contains('DELETE resources/r9/'));
    expect(find.text('Aucun doublon à vérifier.'), findsOneWidget);
  });

  testWidgets('les pages d’administration sont fermées aux autres', (
    tester,
  ) async {
    role = 'DIRIGEANT';
    await start(tester);
    await openMenu(tester, 'Paramètres');
    for (final name in ['Corbeille', 'Signalements', 'Doublons']) {
      expect(find.text(name), findsNothing);
    }
  });

  testWidgets('glisser passe d’un onglet à l’autre, le bouton suit', (
    tester,
  ) async {
    await start(tester);
    bool on(String label) => tester
        .widgetList<Semantics>(
          find.ancestor(of: find.text(label), matching: find.byType(Semantics)),
        )
        .any((s) => s.properties.selected ?? false);
    Future<void> swipe(double by) async {
      await tester.flingFrom(const Offset(180, 560), Offset(by, 0), 1200);
      await tester.pumpAndSettle();
    }

    expect(on('Accueil'), isTrue);
    await swipe(300); // rien avant l'accueil
    expect(on('Accueil'), isTrue);
    for (final label in ['Bibliothèque', 'Recherche', 'Playlists']) {
      await swipe(-300);
      expect(on(label), isTrue, reason: label);
    }
    await swipe(-300);
    expect(on('Playlists'), isTrue);
    await swipe(300);
    expect(on('Recherche'), isTrue);
    // Un bouton traverse plusieurs pages sans s'arrêter en route.
    await tap(tester, find.text('Accueil'));
    expect(on('Accueil'), isTrue);
    await tap(tester, find.text('Playlists'));
    expect(on('Playlists'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('l’ouverture animée se termine toute seule', (tester) async {
    await startApp(
      tester,
      server,
      MemoryStore({'intro_seen': '1', 'refresh_token': 'r'}),
      opening: const Duration(milliseconds: 1600),
    );
    // Les barres dansent sans fin : la page n'a pu se calmer qu'une fois finie.
    expect(find.byType(SoundLoader), findsNothing);
    expect(find.text('Grâce infinie'), findsWidgets);
  });
}
