import 'dart:convert';

import 'package:authentic_sounds/core/widgets.dart';
import 'package:authentic_sounds/features/auth/intro_pages.dart';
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
        'GET works/': (_) => (200, page([song()])),
        'GET works/w1/': (_) => (200, song()),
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
    expect(find.text('Écoute ta voix, suis ta partition.'), findsOneWidget);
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
    expect(find.text('Vérifie les champs signalés.'), findsOneWidget);

    expect(find.text('Ministère'), findsNothing);
    await tapText(tester, 'Homme');
    await choose(tester, 'Ministère', 'Diacre');
    await tapText(tester, 'Femme');
    expect(find.text('Ministère'), findsNothing);

    for (final (label, value) in [
      ('Nom', 'Kabongo'),
      ('Prénom', 'Esther'),
      ('Adresse e-mail', 'esther@exemple.cd'),
      ('Téléphone', '0820 555 027'),
      ('Mot de passe', 'Violon-et-basse-42'),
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
    await choose(tester, 'Communauté', 'Cité Verte');
    await tapText(tester, 'Recevoir mon code');

    final form = fake.calls.last;
    expect(form.url.path, endsWith('auth/register/'));
    final json = jsonDecode(form.body) as Map<String, dynamic>;
    expect(json['community'], 'c1');
    expect(json['sex'], 'F');
    expect(json.containsKey('ministry'), isFalse);
    expect(json.containsKey('role'), isFalse);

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
    expect(find.text('Audio 4:12 · pas de partition'), findsOneWidget);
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

  testWidgets('recherche : attend la fin de la frappe et filtre', (
    tester,
  ) async {
    final fake = server();
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Recherche');
    fake.calls.clear();
    for (final text in ['g', 'gr', 'grâce']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(fake.calls, hasLength(1));
    expect(fake.calls.single.url.queryParameters, {'search': 'grâce'});
    for (final filter in ['Alto', 'Audio']) {
      await tester.tap(find.widgetWithText(ChoiceButton, filter));
      await tester.pumpAndSettle();
    }
    expect(fake.calls.last.url.queryParameters, {
      'search': 'grâce',
      'kind': 'AUDIO',
      'voice': 'A',
    });
  });

  testWidgets('la bibliothèque charge la suite en défilant', (tester) async {
    final fake = server({
      'GET works/': (request) =>
          (request.url as Uri).queryParameters['page'] == '2'
          ? (200, page([song(id: 'w99', title: 'Le dernier')]))
          : (
              200,
              page([
                for (var i = 0; i < 30; i++) song(id: 'w$i', title: 'Chant $i'),
              ], next: 'http://x/?page=2'),
            ),
    });
    await startApp(tester, fake, MemoryStore(visitor));
    await tapText(tester, 'Bibliothèque');
    await tester.scrollUntilVisible(
      find.text('Le dernier'),
      400,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(find.text('Le dernier'), findsOneWidget);
  });

  testWidgets('sans réseau : le membre entre, et peut réessayer', (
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
    await tapText(tester, 'Profil');
    expect(find.text('Choriste'), findsOneWidget);
    expect(find.text('Mont Ngafula'), findsOneWidget);
    await tapText(tester, 'Se déconnecter');
    expect(find.text('Tu visites sans compte'), findsOneWidget);
    expect(fake.paths.last, 'POST auth/logout/');
    expect(store.values.keys, ['intro_seen']);
  });

  testWidgets('grands caractères du téléphone : rien ne déborde', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await startApp(tester, server(), MemoryStore(visitor));
    for (final tab in ['Bibliothèque', 'Recherche', 'Profil', 'Accueil']) {
      await tapText(tester, tab);
    }
    await tapText(tester, 'Grâce infinie');
    expect(tester.takeException(), isNull);
  });
}
