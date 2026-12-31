import 'dart:convert';
import 'dart:typed_data';

import 'package:authentic_sounds/core/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Map<String, dynamic> body(http.Request request) =>
    jsonDecode(request.body) as Map<String, dynamic>;

void main() {
  setUpAll(loadFonts);

  late FakeServer server;
  late Map<String, dynamic> me;
  Map<String, dynamic>? request;

  setUp(() {
    me = member();
    request = null;
    server = FakeServer({
      'GET works/changes/': (_) => (200, changes([song()])),
      'GET categories/': (_) => (200, <Object>[]),
      'GET lists/': (_) => (200, <Object>[]),
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'GET me/': (_) => (200, me),
      'GET me/leader-request/': (_) => (200, request),
      'POST me/leader-request/': (sent) =>
          (200, request = {'status': 'PENDING', 'reason': '', ...body(sent)}),
      'DELETE me/leader-request/': (_) {
        request = {'status': 'CANCELLED', 'reason': ''};
        return (204, null);
      },
      'GET users/u1/photo/': (_) => (200, onePixel),
      'GET users/u2/photo/': (_) => (200, onePixel),
      'PUT me/photo/': (_) =>
          (200, me = {...me, 'photo': '/api/v1/users/u1/photo/?v=1'}),
      'DELETE me/photo/': (_) => (200, me = {...me, 'photo': null}),
    });
  });

  Future<void> start(WidgetTester tester, {Size size = const Size(360, 740)}) =>
      startApp(
        tester,
        server,
        MemoryStore({
          'intro_seen': '1',
          'refresh_token': 'r',
          'member': jsonEncode(me),
        }),
        size: size,
        picture: () async => Uint8List.fromList(onePixel),
      );

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target.last);
    await tester.pumpAndSettle();
    await tester.tap(target.last);
    await tester.pumpAndSettle();
  }

  Future<void> write(WidgetTester tester, String label, String text) async {
    await tester.enterText(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is AppField && w.label == label),
        matching: find.byType(EditableText),
      ),
      text,
    );
    await tester.pumpAndSettle();
  }

  /// Remonte tout en haut, puis tire pour actualiser.
  Future<void> refresh(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Mon profil'));
    for (var i = 0; i < 2; i++) {
      await tester.fling(find.text('Mon profil'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
    }
  }

  AppButton button(WidgetTester tester, String label) =>
      tester.widget(find.widgetWithText(AppButton, label).last);

  testWidgets('choriste : demander, annuler, refus, puis accord', (
    tester,
  ) async {
    await start(tester);
    await openMenu(tester, 'Mon profil');
    await tap(tester, find.text('Demander à être dirigeant'));
    await write(tester, 'Message (facultatif)', 'Je dirige les altos');
    await capture(tester, 'demande-envoyer');
    await tap(tester, find.text('Envoyer ma demande'));
    expect(request!['message'], 'Je dirige les altos');
    expect(find.textContaining('Tu restes choriste'), findsOneWidget);
    await capture(tester, 'demande-en-attente');
    await tap(tester, find.text('Abandonner ma demande'));
    await capture(tester, 'demande-abandonner');
    await tap(tester, find.text('Garder'));
    expect(request!['status'], 'PENDING');
    await tap(tester, find.text('Abandonner ma demande'));
    await tap(tester, find.text('Abandonner'));
    expect(find.text('Demande abandonnée.'), findsOneWidget);
    expect(find.text('Demander à être dirigeant'), findsOneWidget);

    request = {'status': 'REFUSED', 'reason': 'Parlons-en dimanche'};
    await refresh(tester);
    expect(
      find.textContaining('Parlons-en dimanche', skipOffstage: false),
      findsOneWidget,
    );

    request = {'status': 'ACCEPTED', 'reason': ''};
    me = member({
      'role': 'DIRIGEANT',
      'level': 'COMMUNITY',
      'leads': 'Cité Verte',
    });
    await refresh(tester);
    expect(find.text('Dirigeant · Cité Verte'), findsOneWidget);
    expect(find.text('Devenir dirigeant'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo : choisir, valider, puis retirer', (tester) async {
    await start(tester);
    await openMenu(tester, 'Mon profil');
    await tap(tester, find.text('Ajouter ma photo'));
    expect(button(tester, 'Valider').onPressed, isNull);
    await tap(tester, find.text('Choisir une photo'));
    expect(server.paths, isNot(contains('PUT me/photo/')));
    await tap(tester, find.text('Valider'));
    expect(server.paths, contains('PUT me/photo/'));
    expect(server.paths, contains('GET users/u1/photo/'));
    await tap(tester, find.text('Changer ma photo'));
    await capture(tester, 'photo');
    await tap(tester, find.text('Retirer ma photo'));
    await tap(tester, find.text('Valider'));
    expect(find.text('Ajouter ma photo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dirigeant : une demande se refuse ou s’accepte', (tester) async {
    me = member({
      'role': 'DIRIGEANT',
      'level': 'DISTRICT',
      'leads': 'Mont Ngafula',
    });
    var waiting = [
      for (final (id, name) in [('q1', 'Ruth Mbuyi'), ('q2', 'Paul Ilunga')])
        {
          'id': id,
          'user': 'u2',
          'name': name,
          'photo': id == 'q1' ? '/api/v1/users/u2/photo/?v=1' : null,
          'ministry': null,
          'community': 'Cité Verte',
          'flock': 'Nord',
          'district': 'Mont Ngafula',
          'message': id == 'q1' ? 'Je dirige les répétitions' : '',
          'created_at': '2026-12-29T10:00:00Z',
        },
    ];
    server.routes['GET leader-requests/'] = (_) =>
        (200, {'count': waiting.length, 'next': null, 'results': waiting});
    for (final id in ['q1', 'q2']) {
      server.routes['GET leader-requests/$id/'] = (_) => (
        200,
        {
          'id': id,
          'message': '',
          'created_at': '2026-12-29T10:00:00Z',
          'user': member({
            'id': 'u2',
            'nom': 'Mbuyi',
            'postnom': 'Kalala',
            'prenom': 'Ruth',
            'phone': id == 'q1' ? '+243810555014' : '',
            'email': 'ruth@exemple.cd',
            'voice': 'A',
            'photo': null,
            'created_at': '2026-12-20T10:00:00Z',
          }),
          'past': [
            if (id == 'q1')
              {
                'message': '',
                'status': 'REFUSED',
                'reason': 'Pas encore',
                'created_at': '2026-12-21T10:00:00Z',
                'decided_at': '2026-12-22T10:00:00Z',
              },
          ],
        },
      );
    }
    String? reason;
    server.routes['POST leader-requests/q1/refuse/'] = (sent) {
      reason = body(sent)['reason'] as String;
      waiting = waiting.sublist(1);
      return (204, null);
    };
    server.routes['POST leader-requests/q2/accept/'] = (_) {
      waiting = [];
      return (204, null);
    };
    await start(tester);
    await capture(tester, 'accueil-dirigeant');
    await tap(tester, find.text('2 demandes à examiner'));
    await capture(tester, 'demandes');
    await tap(tester, find.text('Ruth Mbuyi'));
    expect(button(tester, 'Valider').onPressed, isNull);
    for (final text in [
      '+243810555014',
      'ruth@exemple.cd',
      'Alto',
      'Kinshasa',
      '20 décembre 2026',
      'Demande refusée le 22 décembre 2026 : Pas encore',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('Non renseigné'), findsNothing);
    await capture(tester, 'demande-fiche');
    await tap(tester, find.text('Refuser'));
    await write(tester, 'Motif (facultatif)', 'Parlons-en');
    await capture(tester, 'demande-repondre');
    await tap(tester, find.text('Valider'));
    expect(reason, 'Parlons-en');
    expect(find.text('Ruth Mbuyi'), findsNothing);
    await tap(tester, find.text('Paul Ilunga'));
    expect(find.text('Non renseigné'), findsOneWidget);
    await tap(tester, find.text('Accepter'));
    await tap(tester, find.text('Valider'));
    expect(find.text('Aucune demande en attente.'), findsOneWidget);
    // Les membres et les structures restent aux administrateurs.
    await tap(tester, find.byTooltip('Retour'));
    await openMenu(tester, 'Paramètres');
    expect(find.text('Demandes des choristes'), findsOneWidget);
    expect(find.text('Membres et rôles'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('membres', () {
    late Map<String, dynamic> ruth;
    late List<Map<String, dynamic>> sent;

    setUp(() {
      sent = [];
      ruth = member({
        'id': 'u2',
        'prenom': 'Ruth',
        'nom': 'Mbuyi',
        'level': '',
        'leads': null,
        'role_changes': <Object>[],
        'community': {
          'id': 'c1',
          'name': 'Cité Verte',
          'flock': 'Nord',
          'district': 'Mont Ngafula',
          'field': 'Kinshasa',
        },
      });
      server.routes.addAll({
        'GET leader-requests/': (_) =>
            (200, {'count': 0, 'next': null, 'results': <Object>[]}),
        'GET users/': (_) => (
          200,
          {
            'count': 1,
            'next': null,
            'results': [ruth],
          },
        ),
        'GET users/u2/': (_) => (200, ruth),
        'POST users/u2/role/': (request) {
          final json = body(request);
          sent.add(json);
          ruth = {
            ...ruth,
            ...json,
            'leads': 'Nord',
            'role_changes': [
              {
                'old_role': 'CHORISTE',
                'new_role': json['role'],
                'level': json['level'] ?? '',
                'reason': json['reason'],
                'changed_by': 'Esther Kabongo',
                'created_at': '2026-12-29T10:00:00Z',
              },
            ],
          };
          return (200, ruth);
        },
      });
    });

    Future<void> open(WidgetTester tester) async {
      await openMenu(tester, 'Paramètres');
      await tap(tester, find.text('Membres et rôles'));
      await tap(tester, find.text('Ruth Mbuyi'));
    }

    testWidgets('l’administrateur donne un rôle et un niveau', (tester) async {
      me = member({'role': 'ADMIN'});
      await start(tester);
      await open(tester);
      expect(find.text('Sous-administrateur'), findsOneWidget);
      await tap(tester, find.text('Dirigeant'));
      await tap(tester, find.text('Bergerie Nord'));
      await tap(tester, find.text('Valider'));
      expect(find.text('Écris le motif.'), findsOneWidget);
      await write(tester, 'Motif', 'Nommée par le comité');
      await capture(tester, 'membre-role');
      await tap(tester, find.text('Valider'));
      expect(sent.single, {
        'role': 'DIRIGEANT',
        'level': 'FLOCK',
        'reason': 'Nommée par le comité',
      });
      expect(find.text('Dirigeant · Nord'), findsOneWidget);
      expect(find.textContaining('Choriste → Dirigeant'), findsOneWidget);
      await tap(tester, find.byTooltip('Retour'));
      await capture(tester, 'membres');
      expect(tester.takeException(), isNull);
    });

    testWidgets('le sous-administrateur ne nomme pas d’administrateur', (
      tester,
    ) async {
      me = member({'role': 'SOUS_ADMIN'});
      await start(tester);
      await open(tester);
      expect(find.text('Dirigeant'), findsOneWidget);
      expect(find.text('Sous-administrateur'), findsNothing);
      await tap(tester, find.byTooltip('Retour'));
      ruth = {...ruth, 'role': 'ADMIN'};
      await tap(tester, find.text('Ruth Mbuyi'));
      expect(find.textContaining('Seul l’administrateur'), findsOneWidget);
      expect(find.text('Valider'), findsNothing);
    });

    testWidgets('grands caractères : rien ne déborde', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      me = member({'role': 'ADMIN'});
      await start(tester, size: const Size(320, 640));
      await open(tester);
      await tap(tester, find.text('Dirigeant'));
      expect(tester.takeException(), isNull);
      await tap(tester, find.byTooltip('Retour'));
      await tap(tester, find.byTooltip('Retour'));
      await tap(tester, find.byTooltip('Retour'));
      await openMenu(tester, 'Mon profil');
      expect(tester.takeException(), isNull);
    });
  });
}
