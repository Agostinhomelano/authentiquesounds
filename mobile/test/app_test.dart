import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/core/widgets.dart';
import 'package:authentic_sounds/features/auth/intro_pages.dart';
import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

Finder field(String label) => find.descendant(
  of: find.widgetWithText(AppField, label),
  matching: find.byType(TextField),
);

Future<void> tapText(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String label, String option) async {
  await tapText(tester, label);
  await tapText(tester, option);
}

void main() {
  setUpAll(loadFonts);

  final visitor = {'intro_seen': '1'};
  const sent = {'challenge_id': 'ch1', 'retry_after': 60, 'detail': 'Envoyé.'};
  const tokens = {'access': 'a1', 'refresh': 'r1'};

  FakeServer server([Map<String, Reply Function(dynamic)> more = const {}]) =>
      FakeServer({
        'GET works/changes/': (_) => (200, changes([song()])),
        'GET categories/': (_) => (
          200,
          [
            {'id': 'k1', 'label': 'Louanges'},
          ],
        ),
        'GET me/': (_) => (200, member()),
        for (final MapEntry(:key, :value) in more.entries)
          key: (request) => value(request),
      });

  testWidgets('première ouverture : présentation, puis visite sans compte', (
    tester,
  ) async {
    final store = MemoryStore();
    await startApp(tester, server(), store);
    expect(find.text('Écoute ta voix, suis les paroles.'), findsOneWidget);
    await tapText(tester, 'Visiter sans compte');
    expect(find.text('Bienvenue'), findsOneWidget);
    expect(find.text('Grâce infinie'), findsOneWidget);
    expect(store.values['intro_seen'], '1');
  });

  testWidgets('l’accueil ouvert directement passe par la présentation', (
    tester,
  ) async {
    await startApp(tester, server(), MemoryStore());
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    for (final address in ['/home', '/']) {
      router.go(address);
      await tester.pumpAndSettle();
      expect(find.text('Visiter sans compte'), findsOneWidget);
    }
  });

  testWidgets('petit téléphone couché : rien ne déborde', (tester) async {
    tester.view.physicalSize = const Size(568, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: SplashPage()));
    expect(tester.takeException(), isNull);
    await startApp(tester, server(), MemoryStore(), size: const Size(568, 320));
    await tapText(tester, 'Visiter sans compte');
    expect(tester.takeException(), isNull);
  });

  testWidgets('connexion : erreur affichée, puis accueil au prénom', (
    tester,
  ) async {
    var tries = 0;
    final fake = server({
      'POST auth/login/': (_) => ++tries == 1
          ? (401, {'detail': 'E-mail ou mot de passe incorrect.'})
          : (200, tokens),
    });
    final store = MemoryStore(visitor);
    await startApp(tester, fake, store);
    await tapText(tester, 'Se connecter');
    await tapText(tester, 'Se connecter');
    expect(find.text('Écris ton adresse e-mail.'), findsOneWidget);
    expect(tries, 0);
    await tester.enterText(field('Adresse e-mail'), 'esther@exemple.cd');
    await tester.enterText(field('Mot de passe'), 'secret-secret');
    await tapText(tester, 'Se connecter');
    expect(find.text('E-mail ou mot de passe incorrect.'), findsOneWidget);
    await tapText(tester, 'Se connecter');
    expect(find.text('Bonjour Esther'), findsOneWidget);
    expect(store.values['refresh_token'], 'r1');
  });

  testWidgets('compte pas encore confirmé : on arrive au code', (tester) async {
    final fake = server({
      'POST auth/login/': (_) =>
          (403, {...sent, 'code': 'email_not_verified', 'detail': 'Confirme.'}),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Se connecter');
    await tester.enterText(field('Adresse e-mail'), 'esther@exemple.cd');
    await tester.enterText(field('Mot de passe'), 'secret-secret');
    await tapText(tester, 'Se connecter');
    expect(find.text('Entre le code reçu'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('inscription : le ministère n’existe que pour un homme', (
    tester,
  ) async {
    List<Map<String, String>> named(String id, String name) => [
      {'id': id, 'name': name},
    ];
    final fake = server({
      'GET fields/': (_) => (200, named('f1', 'Kinshasa')),
      'GET districts/': (_) => (200, named('d1', 'Mont Ngafula')),
      'GET flocks/': (_) => (200, named('b1', 'Bergerie Nord')),
      'GET communities/': (_) => (200, named('c1', 'Cité Verte')),
      'GET ministries/': (_) => (
        200,
        [
          {'id': 'm1', 'label': 'Diacre'},
        ],
      ),
      'POST auth/register/': (_) => (202, sent),
      'POST auth/verify-email/': (request) =>
          (request.body as String).contains('123456')
          ? (200, tokens)
          : (
              400,
              {
                'code': ['Code faux ou expiré.'],
              },
            ),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Créer un compte');
    await tapText(tester, 'Recevoir mon code');
    expect(
      find.text('Certaines informations sont à corriger.'),
      findsOneWidget,
    );

    expect(find.text('Ministère'), findsNothing);
    await tapText(tester, 'Homme');
    await choose(tester, 'Ministère', 'Diacre');
    await tapText(tester, 'Femme');
    expect(find.text('Ministère'), findsNothing);
    expect(find.text('Choisis ta voix.'), findsOneWidget);
    await tapText(tester, 'Soprano');

    for (final (label, value) in [
      ('Nom', 'Kabongo'),
      ('Prénom', 'Esther'),
      ('Adresse e-mail', 'esther@exemple.cd'),
      ('Téléphone', '0820 555 027'),
      ('Mot de passe', 'Violon-et-basse-42'),
      ('Confirmer le mot de passe', 'violon-et-basse-42'),
    ]) {
      await tester.scrollUntilVisible(
        field(label),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(field(label), value);
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(
      find.text('Champ apostolique'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await choose(tester, 'Champ apostolique', 'Kinshasa');
    await choose(tester, 'District', 'Mont Ngafula');
    expect(find.text('Bergerie (facultatif)'), findsOneWidget);
    await choose(tester, 'Communauté', 'Cité Verte');
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await capture(tester, 'inscription-demande');
    await tapText(tester, 'Recevoir mon code');
    expect(
      find.text('Les deux mots de passe sont différents.'),
      findsOneWidget,
    );
    expect(fake.paths, isNot(contains('POST auth/register/')));
    await tester.enterText(
      field('Confirmer le mot de passe'),
      'Violon-et-basse-42',
    );
    await tapText(tester, 'Recevoir mon code');

    final form = fake.calls.last;
    expect(form.url.path, endsWith('auth/register/'));
    final json = jsonDecode(form.body) as Map<String, dynamic>;
    expect(json['community'], 'c1');
    expect(json['sex'], 'F');
    expect(json['voice'], 'S');
    expect(json.containsKey('ministry'), isFalse);
    expect(json.containsKey('role'), isFalse);
    expect(json.containsKey('confirm'), isFalse);
    expect(json['leader_request'], isTrue);

    // Le code complet part tout seul.
    await tester.enterText(find.byType(TextField), '000000');
    await tester.pumpAndSettle();
    expect(find.text('Code faux ou expiré.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pumpAndSettle();
    expect(find.text('Bonjour Esther'), findsOneWidget);
  });

  testWidgets('fiche d’un chant, puis ses paroles agrandies', (tester) async {
    await startApp(tester, server(), MemoryStore(visitor));
    await tapText(tester, 'Grâce infinie');
    expect(find.text('Audio 4:12'), findsOneWidget);
    expect(find.text('2 couplets · refrain · Français'), findsOneWidget);
    await tapText(tester, 'Lire les paroles');
    expect(find.text('Couplet 2'), findsOneWidget);
    double size() =>
        tester.widget<Text>(find.text('Ta lumière me guide')).style!.fontSize!;
    final before = size();
    await tester.tap(find.byTooltip('Agrandir le texte'));
    await tester.pumpAndSettle();
    expect(size(), greaterThan(before));
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    expect(find.text('Lire les paroles'), findsOneWidget);
  });

  testWidgets('paroles : original, traduction, ou les deux', (tester) async {
    final latin = {
      ...resource(
        'r2',
        'LYRICS',
        text: '[Dies irae]\nDies iræ, dies illa\n\n[Tuba mirum]\nTuba mirum',
        translation:
            '[Dies irae]\nJour de colère\n\n[Tuba mirum]\nLa trompette',
      ),
      'language': 'Latin',
    };
    final fake = server({
      'GET works/changes/': (_) => (
        200,
        changes([
          song(resources: [latin]),
        ]),
      ),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Grâce infinie');
    expect(find.textContaining('Latin · traduction'), findsOneWidget);
    await tapText(tester, 'Lire les paroles');
    expect(find.text('Tuba mirum'), findsNWidgets(2)); // le nom et le texte
    expect(find.text('Jour de colère'), findsNothing);
    await tapText(tester, 'Français');
    expect(find.text('Dies iræ, dies illa'), findsNothing);
    expect(find.text('Jour de colère'), findsOneWidget);
    await tapText(tester, 'Les deux');
    expect(find.text('Dies iræ, dies illa'), findsOneWidget);
    expect(find.text('La trompette'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deux versions complètes partagent les paroles', (tester) async {
    final both = song();
    (both['versions'] as List).add({
      'id': 'v2',
      'label': 'Version lente',
      'key_signature': '',
      'arranger': '',
      'resources': [resource('r5', 'AUDIO')],
    });
    final fake = server({
      'GET works/changes/': (_) => (200, changes([both])),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Grâce infinie');
    expect(find.text('2 disponibles'), findsOneWidget);
    await tapText(tester, 'Version lente');
    expect(find.byTooltip('Écouter Complet'), findsOneWidget);
    expect(find.text('Ajouter des paroles'), findsNothing);
    await capture(tester, 'versions-chant');
    await tapText(tester, 'Lire les paroles');
    expect(find.textContaining('Ta grâce m’a trouvé'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recherche : attend la fin de la frappe et filtre', (
    tester,
  ) async {
    final fake = server({
      'GET works/changes/': (_) => (
        200,
        changes([
          song(),
          song(
            id: 'w2',
            title: 'Grâce du matin',
            resources: [resource('r9', 'SCORE')],
          ),
          song(
            id: 'w3',
            title: 'Alléluia',
            resources: [resource('r8', 'AUDIO', voice: 'S')],
          ),
        ]),
      ),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Recherche');
    expect(find.text('3 chants'), findsOneWidget);
    fake.calls.clear();
    for (final text in ['g', 'gr', 'GRACE']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('3 chants'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('2 chants'), findsOneWidget);
    for (final filter in ['Alto', 'Audio']) {
      await tester.tap(find.widgetWithText(ChoiceButton, filter));
      await tester.pumpAndSettle();
    }
    expect(find.text('1 chant'), findsOneWidget);
    expect(fake.calls, isEmpty); // tout se passe sur le téléphone
  });

  testWidgets('la bibliothèque charge la suite en défilant', (tester) async {
    final fake = server({
      'GET works/changes/': (_) => (
        200,
        changes([
          for (var i = 0; i < 70; i++)
            song(id: 'w$i', title: 'Chant ${'$i'.padLeft(2, '0')}'),
        ]),
      ),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Bibliothèque');
    expect(find.text('70 chants'), findsOneWidget);
    expect(find.text('Chant 69'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Chant 69'),
      400,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .hitTestable()
          .first,
    );
    expect(find.text('Chant 69'), findsOneWidget);
  });

  testWidgets('tout premier démarrage sans réseau : on peut réessayer', (
    tester,
  ) async {
    final fake = server()..offline = true;
    final store = MemoryStore({
      ...visitor,
      'refresh_token': 'r1',
      'member': jsonEncode(member()),
    });
    await startApp(tester, fake, store);
    expect(find.text('Bonjour Esther'), findsOneWidget);
    expect(find.textContaining('Pas de connexion'), findsOneWidget);
    fake
      ..offline = false
      ..routes['POST auth/refresh/'] = (_) => (200, tokens);
    await tapText(tester, 'Réessayer');
    expect(find.text('Grâce infinie'), findsOneWidget);
  });

  testWidgets('mode avion : liste, recherche, fiche et paroles', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('songs');
    addTearDown(() => folder.deleteSync(recursive: true));
    QueryExecutor memory() => NativeDatabase(File('${folder.path}/s.sqlite'));
    await startApp(tester, server(), MemoryStore(visitor), memory: memory());
    expect(find.text('Grâce infinie'), findsOneWidget);
    // L'application est fermée, puis rouverte sans réseau.
    await tester.pumpWidget(const SizedBox());
    final fake = server()..offline = true;
    await startApp(tester, fake, MemoryStore(visitor), memory: memory());
    expect(find.textContaining('Pas de connexion'), findsNothing);
    await tapText(tester, 'Bibliothèque');
    await tapText(tester, 'Louanges');
    expect(find.text('Aucun chant dans cette catégorie.'), findsOneWidget);
    await tapText(tester, 'Recherche');
    await tester.enterText(find.byType(TextField), 'lumiere guide');
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tapText(tester, 'Grâce infinie');
    await tapText(tester, 'Lire les paroles');
    expect(find.text('Ta lumière me guide'), findsOneWidget);
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    // Tout en haut d'abord : ensuite seulement, tirer met à jour.
    await tester.ensureVisible(find.byTooltip('Retour'));
    await tester.drag(find.text('Lire les paroles'), const Offset(0, 60));
    await tester.pumpAndSettle();
    await tester.fling(
      find.text('Lire les paroles'),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Pas de connexion'), findsOneWidget);
    expect(find.text('Lire les paroles'), findsOneWidget);
  });

  testWidgets('au retour dans l’application, un chant retiré disparaît', (
    tester,
  ) async {
    final fake = server();
    await startApp(tester, fake, MemoryStore(visitor));
    expect(find.text('Grâce infinie'), findsOneWidget);
    fake.routes['GET works/changes/'] = (_) => (
      200,
      changes(
        [song(id: 'w2', title: 'Nouveau chant')],
        seq: 3,
        removed: ['w1'],
      ),
    );
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('Grâce infinie'), findsNothing);
    expect(find.text('Nouveau chant'), findsOneWidget);
  });

  testWidgets('un nouveau chant arrive tout seul', (tester) async {
    var songs = [song()];
    var seq = 1;
    final fake = server({
      'GET works/changes/': (_) => (200, changes(songs, seq: seq)),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    songs = [song(), song(id: 'w2', title: 'Nzambe malamu')];
    seq = 2;
    expect(find.text('Nzambe malamu'), findsNothing);
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
    expect(find.text('Nzambe malamu'), findsOneWidget);
  });

  testWidgets('session expirée : le compte reste ouvert sur le téléphone', (
    tester,
  ) async {
    var open = false;
    final fake = server({
      'POST auth/refresh/': (_) => open
          ? (200, tokens)
          : (401, {'detail': 'Expirée.', 'code': 'token_not_valid'}),
      'POST auth/login/': (_) {
        open = true;
        return (200, tokens);
      },
      'GET me/': (_) => open ? (200, member()) : (401, {'detail': 'Non.'}),
      'GET lists/': (_) => open ? (200, <Object>[]) : (401, {'detail': 'Non.'}),
    });
    final store = MemoryStore({
      ...visitor,
      'refresh_token': 'r0',
      'member': jsonEncode(member()),
    });
    await startApp(tester, fake, store);
    expect(find.text('Bonjour Esther'), findsOneWidget);
    expect(find.text('Grâce infinie'), findsWidgets);
    expect(store.values.keys, containsAll(['member']));
    expect(store.values['refresh_token'], isNull);
    await capture(tester, 'session-expiree');
    await tapText(tester, 'Se reconnecter');
    expect(find.text(member()['email'] as String), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'motdepasse');
    await tapText(tester, 'Se connecter');
    expect(find.text('Bonjour Esther'), findsOneWidget);
    expect(find.text('Se reconnecter'), findsNothing);
  });

  testWidgets('session fermée exprès : le compte quitte le téléphone', (
    tester,
  ) async {
    final fake = server({
      'POST auth/refresh/': (_) => (
        401,
        {
          'detail': 'Ton compte est maintenant ouvert sur un autre téléphone.',
          'code': 'session_closed',
        },
      ),
      'GET me/': (_) => (401, {'detail': 'Non.'}),
      'GET lists/': (_) => (401, {'detail': 'Non.'}),
    });
    final store = MemoryStore({
      ...visitor,
      'refresh_token': 'r0',
      'member': jsonEncode(member()),
    });
    await startApp(tester, fake, store);
    expect(find.text('Bienvenue'), findsOneWidget);
    expect(find.textContaining('sur un autre téléphone'), findsOneWidget);
    await capture(tester, 'autre-telephone');
    expect(store.values.keys, ['intro_seen']);
  });

  testWidgets('profil, puis déconnexion', (tester) async {
    final fake = server({
      'POST auth/refresh/': (_) => (200, tokens),
      'POST auth/logout/': (_) => (200, null),
    });
    final store = MemoryStore({
      ...visitor,
      'refresh_token': 'r0',
      'member': jsonEncode(member()),
    });
    await startApp(tester, fake, store);
    await openMenu(tester, 'Mon profil');
    expect(find.text('Choriste'), findsOneWidget);
    expect(find.text('Mont Ngafula'), findsOneWidget);
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    await openMenu(tester, 'Paramètres');
    await tapText(tester, 'Se déconnecter');
    expect(find.text('Bienvenue'), findsOneWidget);
    expect(fake.paths.last, 'POST auth/logout/');
    expect(store.values.keys, ['intro_seen']);
  });

  testWidgets('grands caractères du téléphone : rien ne déborde', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await startApp(tester, server(), MemoryStore(visitor));
    for (final tab in ['Bibliothèque', 'Recherche', 'Playlists', 'Accueil']) {
      await tapText(tester, tab);
    }
    await tapText(tester, 'Grâce infinie');
    expect(tester.takeException(), isNull);
  });

  Future<FakeServer> signedIn(
    WidgetTester tester,
    Map<String, dynamic> json, [
    Map<String, Reply Function(dynamic)> more = const {},
  ]) async {
    final fake = server({
      'POST auth/refresh/': (_) => (200, tokens),
      'GET me/': (_) => (200, json),
      ...more,
    });
    await startApp(
      tester,
      fake,
      MemoryStore({
        ...visitor,
        'refresh_token': 'r0',
        'member': jsonEncode(json),
      }),
    );
    await openMenu(tester, 'Mon profil');
    return fake;
  }

  final esther = member({
    'community': {
      'id': 'c1',
      'name': 'Cité Verte',
      'flock': null,
      'flock_id': null,
      'district': 'Mont Ngafula',
      'district_id': 'd1',
      'field': 'Kinshasa',
      'field_id': 'f1',
    },
  });

  testWidgets('modifier mon compte : seul ce qui change est envoyé', (
    tester,
  ) async {
    final fake = await signedIn(tester, esther, {
      'GET fields/': (_) => (
        200,
        [
          {'id': 'f1', 'name': 'Kinshasa'},
        ],
      ),
      'GET districts/': (_) => (
        200,
        [
          {'id': 'd1', 'name': 'Mont Ngafula'},
        ],
      ),
      'GET flocks/': (_) => (200, <Object>[]),
      'GET communities/': (_) => (
        200,
        [
          {'id': 'c1', 'name': 'Cité Verte'},
          {'id': 'c2', 'name': 'Kimwenza'},
        ],
      ),
      'PATCH me/': (_) => (200, {...esther, 'nom': 'Mbuyi'}),
    });
    expect(find.text('Structures de l’Église'), findsNothing);
    await tapText(tester, 'Modifier mon compte');
    expect(find.text('Kabongo'), findsOneWidget);
    expect(find.text('Mont Ngafula'), findsOneWidget);
    // Ce district n'a que des communautés.
    expect(find.text('Bergerie (facultatif)'), findsNothing);
    await tester.enterText(field('Nom'), '');
    await tapText(tester, 'Enregistrer');
    expect(find.text('À remplir.'), findsOneWidget);
    await tester.enterText(field('Nom'), 'Mbuyi');
    await tester.pumpAndSettle();
    await choose(tester, 'Communauté', 'Kimwenza');
    await tapText(tester, 'Enregistrer');
    expect(jsonDecode(fake.calls.last.body), {
      'nom': 'Mbuyi',
      'community': 'c2',
    });
    expect(find.text('Esther Mbuyi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changer son mot de passe', (tester) async {
    final fake = await signedIn(tester, esther, {
      'POST me/password/': (request) =>
          (request.body as String).contains('ancien-bon')
          ? (200, {'access': 'a2', 'refresh': 'r2'})
          : (
              400,
              {
                'current_password': ['Mot de passe actuel incorrect.'],
              },
            ),
    });
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    await openMenu(tester, 'Paramètres');
    await tapText(tester, 'Changer mon mot de passe');
    await tester.enterText(field('Mot de passe actuel'), 'faux');
    await tester.enterText(field('Nouveau mot de passe'), 'Harpe-et-luth-7');
    await tester.enterText(field('Confirmer le mot de passe'), 'autre');
    await tapText(tester, 'Changer le mot de passe');
    expect(
      find.text('Les deux mots de passe sont différents.'),
      findsOneWidget,
    );
    expect(fake.paths, isNot(contains('POST me/password/')));
    await tester.enterText(
      field('Confirmer le mot de passe'),
      'Harpe-et-luth-7',
    );
    await tapText(tester, 'Changer le mot de passe');
    expect(find.text('Mot de passe actuel incorrect.'), findsOneWidget);
    await tester.enterText(field('Mot de passe actuel'), 'ancien-bon');
    await tapText(tester, 'Changer le mot de passe');
    expect(find.text('Mot de passe changé.'), findsOneWidget);
    expect(find.text('Changer mon mot de passe'), findsOneWidget);
  });

  testWidgets('administrateur : ajouter plusieurs districts, puis archiver', (
    tester,
  ) async {
    final districts = <Map<String, dynamic>>[];
    final fake = await signedIn(tester, member({'role': 'ADMIN'}), {
      'GET fields/': (_) => (
        200,
        [
          {'id': 'f1', 'name': 'Mont-Amba', 'is_archived': false},
        ],
      ),
      'GET fields/f1/': (_) =>
          (200, {'id': 'f1', 'name': 'Mont-Amba', 'is_archived': false}),
      'GET districts/': (_) => (200, [...districts]),
      'POST districts/': (request) {
        final json = jsonDecode(request.body as String) as Map<String, dynamic>;
        if (districts.any((d) => d['name'] == json['name'])) {
          return (
            400,
            {
              '__all__': ['Ce district existe déjà dans ce champ.'],
            },
          );
        }
        final row = {
          ...json,
          'id': 'd${districts.length + 1}',
          'is_archived': false,
        };
        districts.add(row);
        return (201, row);
      },
      'PATCH districts/d1/': (request) {
        districts[0] = {
          ...districts[0],
          ...jsonDecode(request.body as String) as Map<String, dynamic>,
        };
        return (200, districts[0]);
      },
    });
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    await openMenu(tester, 'Paramètres');
    await tapText(tester, 'Structures de l’Église');
    await tapText(tester, 'Mont-Amba');
    expect(find.text('Rien pour le moment.'), findsOneWidget);
    await tapText(tester, 'Nouveau district');
    for (final name in ['Lukunga 1', 'Lukunga 2']) {
      await tester.enterText(field('Nom'), name);
      await tapText(tester, 'Ajouter');
      expect(find.text('« $name » est ajouté.'), findsOneWidget);
    }
    await tester.enterText(field('Nom'), 'Lukunga 2');
    await tapText(tester, 'Ajouter');
    expect(find.text('Ce district existe déjà dans ce champ.'), findsOneWidget);
    expect(districts.map((d) => d['field']), ['f1', 'f1']);
    await tapText(tester, 'Terminé');
    await tester.tap(find.byTooltip('Modifier Lukunga 1'));
    await tester.pumpAndSettle();
    await tapText(tester, 'Archiver');
    expect(find.text('Archivé'), findsOneWidget);
    expect(districts.first['is_archived'], isTrue);
    // L'ordre des relectures n'est pas garanti : on vise celle des districts.
    final reread = fake.calls.lastWhere(
      (call) => call.url.path.endsWith('districts/'),
    );
    expect(reread.method, 'GET');
    expect(reread.url.queryParameters, {'archived': 'true', 'field': 'f1'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('administrateur : communautés avec ou sans bergerie', (
    tester,
  ) async {
    Map<String, dynamic> row(String id, String name, [Map? more]) => {
      'id': id,
      'name': name,
      'is_archived': false,
      ...?more,
    };
    final communities = [
      row('c1', 'Cité Verte', {'district': 'd1', 'flock': 'b1'}),
    ];
    final fake = await signedIn(tester, member({'role': 'ADMIN'}), {
      'GET fields/': (_) => (200, [row('f1', 'Mont-Amba')]),
      'GET fields/f1/': (_) => (200, row('f1', 'Mont-Amba')),
      'GET districts/': (_) => (
        200,
        [
          row('d1', 'Lumière', {'field': 'f1'}),
          row('d2', 'Ndanou', {'field': 'f1'}),
        ],
      ),
      'GET districts/d1/': (_) => (200, row('d1', 'Lumière')),
      'GET flocks/': (_) => (
        200,
        [
          row('b1', 'Nord', {'district': 'd1'}),
        ],
      ),
      'GET communities/': (_) => (200, communities),
      'POST communities/': (_) => (201, <String, Object>{}),
      'PATCH flocks/b1/': (_) => (200, <String, Object>{}),
      'PATCH communities/c1/': (_) => (200, <String, Object>{}),
    });
    Map<String, dynamic> sentTo(String path) => jsonDecode(
      fake.calls
          .lastWhere(
            (call) => call.method != 'GET' && call.url.path.endsWith(path),
          )
          .body,
    );
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    await openMenu(tester, 'Paramètres');
    await tapText(tester, 'Structures de l’Église');
    await tapText(tester, 'Mont-Amba');
    await tapText(tester, 'Lumière');
    expect(find.widgetWithText(Pill, 'Nord'), findsOneWidget);

    await tapText(tester, 'Nouvelle communauté');
    expect(find.text('Directement dans le district'), findsOneWidget);
    await tester.enterText(field('Nom'), 'Kimwenza');
    await tapText(tester, 'Ajouter');
    expect(sentTo('communities/'), {'district': 'd1', 'name': 'Kimwenza'});
    await tapText(tester, 'Rattachée à');
    await tapText(tester, 'Nord');
    await tester.enterText(field('Nom'), 'Mama Mobutu');
    await tapText(tester, 'Ajouter');
    expect(sentTo('communities/'), {'flock': 'b1', 'name': 'Mama Mobutu'});
    await tapText(tester, 'Terminé');

    await tester.tap(find.byTooltip('Modifier Cité Verte'));
    await tester.pumpAndSettle();
    expect(find.text('Mont-Amba › Lumière › Nord'), findsOneWidget);
    await tapText(tester, 'Rattachée à');
    await tapText(tester, 'Mont-Amba › Ndanou');
    await tapText(tester, 'Enregistrer');
    expect(sentTo('c1/'), {
      'district': 'd2',
      'flock': null,
      'name': 'Cité Verte',
    });

    await tester.tap(find.byTooltip('Modifier Nord'));
    await tester.pumpAndSettle();
    await tapText(tester, 'District');
    await tapText(tester, 'Mont-Amba › Ndanou');
    await tapText(tester, 'Enregistrer');
    expect(sentTo('b1/'), {'district': 'd2', 'name': 'Nord'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('un choriste ne peut pas ouvrir les structures', (tester) async {
    await signedIn(tester, esther);
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/structures');
    await tester.pumpAndSettle();
    expect(find.text('Bonjour Esther'), findsOneWidget);
  });
}
