import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/core/storage/database.dart';
import 'package:authentic_sounds/core/widgets.dart';
import 'package:authentic_sounds/features/lists/list_sheets.dart';
import 'package:authentic_sounds/features/lists/lists.dart';
import 'package:authentic_sounds/features/lists/lists_pages.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Faux serveur qui garde vraiment les listes et les paroles corrigées.
class Backend extends FakeServer {
  Backend(this.works) : super({}) {
    routes.addAll({
      'GET works/changes/': (_) => (200, changes(works)),
      'GET categories/': (_) => (200, <Object>[]),
      'GET me/': (_) => (200, me),
      'POST auth/refresh/': (_) => (200, {'access': 'a', 'refresh': 'r'}),
      'GET lists/': (_) => (200, lists),
      'POST lists/': (request) {
        final json = body(request);
        final list = {
          'id': 'l${++_last}',
          'date': null,
          'is_shared': false,
          'owner': 'Esther Kabongo',
          'mine': true,
          'works': <String>[],
          ...json,
        };
        lists.insert(0, list);
        _serve(list);
        return (201, list);
      },
      'GET lyrics/mine/': (_) => (
        200,
        {
          'copies': [for (final copy in copies.values) copy],
          'editable': editable,
        },
      ),
      'PUT versions/v1/lyrics/mine/': (request) {
        copies['v1'] = {'version': 'v1', ...body(request)};
        return (200, copies['v1']);
      },
      'DELETE versions/v1/lyrics/mine/': (_) {
        copies.remove('v1');
        return (204, null);
      },
    });
  }

  void hearts() {
    for (final work in works) {
      final id = work['id'] as String;
      routes['PUT favorites/$id/'] = (_) => _love(id, true);
      routes['DELETE favorites/$id/'] = (_) => _love(id, false);
    }
  }

  final List<Map<String, dynamic>> works;
  final lists = <Map<String, dynamic>>[];
  final copies = <String, Map<String, dynamic>>{};
  List<String> editable = [];
  Map<String, dynamic> me = member();
  int _last = 0;

  static Map<String, dynamic> body(http.Request request) =>
      jsonDecode(request.body) as Map<String, dynamic>;

  /// Comme le serveur : créée au premier cœur, le dernier aimé d'abord.
  (int, Object?) _love(String work, bool loved) {
    var list = lists.where((l) => l['kind'] == 'FAVORITE').firstOrNull;
    if (list == null) {
      lists.add(
        list = {
          'id': 'f1',
          'kind': 'FAVORITE',
          'title': 'Favoris',
          'date': null,
          'is_shared': false,
          'owner': 'Esther Kabongo',
          'mine': true,
          'works': <String>[],
        },
      );
    }
    list['works'] = [
      if (loved) work,
      ...(list['works'] as List).where((w) => w != work),
    ];
    return (200, list);
  }

  void share(Map<String, dynamic> list) {
    lists.add(list);
    _serve(list);
  }

  void _serve(Map<String, dynamic> list) {
    final path = 'lists/${list['id']}/';
    routes['PATCH $path'] = (request) => (200, list..addAll(body(request)));
    routes['DELETE $path'] = (_) {
      lists.remove(list);
      return (204, null);
    };
    for (final work in works) {
      final id = work['id'] as String;
      routes['PUT ${path}works/$id/'] = (_) {
        list['works'] = [...(list['works'] as List).where((w) => w != id), id];
        return (200, list);
      };
      routes['DELETE ${path}works/$id/'] = (_) {
        list['works'] = [...(list['works'] as List).where((w) => w != id)];
        return (200, list);
      };
    }
  }
}

void main() {
  setUpAll(loadFonts);

  late Backend server;

  setUp(() {
    server = Backend([
      song(),
      song(id: 'w2', title: 'Chantez au Seigneur'),
      song(id: 'w3', title: 'Source de vie'),
    ]);
  });

  Future<void> start(
    WidgetTester tester, {
    bool account = true,
    NativeDatabase? memory,
    Size size = const Size(360, 740),
    FakeDevice? device,
  }) => startApp(
    tester,
    server,
    MemoryStore({
      'intro_seen': '1',
      if (account) ...{'refresh_token': 'r', 'member': jsonEncode(server.me)},
    }),
    size: size,
    memory: memory,
    device: device,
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

  /// Le réseau revient, puis on rouvre l'application.
  Future<void> comeBack(WidgetTester tester) async {
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  testWidgets('playlist : créer, remplir, ranger, retirer, supprimer', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Bibliothèque'));
    await tap(tester, find.text('Playlists'));
    expect(find.textContaining('Aucune playlist'), findsOneWidget);
    await tap(tester, find.text('Nouvelle playlist'));
    await tap(tester, find.text('Créer'));
    expect(find.text('À remplir.'), findsOneWidget);
    await write(tester, 'Nom', 'Je prépare');
    await capture(tester, 'liste-nouvelle');
    await tap(tester, find.text('Créer'));
    // La liste neuve s'ouvre, et on y ajoute des chants.
    await tap(tester, find.text('Ajouter des chants'));
    await tap(tester, find.text('Source de vie'));
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Chantez au Seigneur'));
    await capture(tester, 'liste-ajouter');
    // Rien n'est enregistré avant « Valider », et quitter ne change rien.
    expect(server.lists.single['works'], isEmpty);
    await tap(tester, find.byTooltip('Retour'));
    expect(server.lists.single['works'], isEmpty);
    await tap(tester, find.text('Ajouter des chants'));
    expect(find.text('Valider'), findsOneWidget);
    await tap(tester, find.text('Source de vie'));
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Chantez au Seigneur'));
    await tap(tester, find.text('Chantez au Seigneur'));
    await tap(tester, find.text('Valider (2)'));
    expect(server.lists.single['works'], ['w3', 'w1']);
    await tap(tester, find.text('Ajouter des chants'));
    await tap(tester, find.text('Chantez au Seigneur'));
    server.offline = true;
    await tap(tester, find.text('Valider (1)'));
    expect(find.text('3 chants'), findsOneWidget);
    expect(server.lists.single['works'], ['w3', 'w1']);
    server.offline = false;
    await comeBack(tester);
    expect(server.lists.single['works'], ['w3', 'w1', 'w2']);
    await tap(tester, find.text('Ranger'));
    await capture(tester, 'liste-ranger');
    final grip = find.byType(ReorderableDragStartListener).first;
    final hold = await tester.startGesture(tester.getCenter(grip));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 8; i++) {
      await hold.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await hold.up();
    await tester.pumpAndSettle();
    expect(server.lists.single['works'], ['w1', 'w2', 'w3']);
    await tap(tester, find.byTooltip('Retirer Chantez au Seigneur'));
    expect(server.lists.single['works'], ['w1', 'w3']);
    await tap(tester, find.text('Terminé'));
    await tap(tester, find.byTooltip('Retour'));
    expect(find.text('2 chants'), findsOneWidget);
    await capture(tester, 'listes');
    // Elle est aussi mise en avant sur l'accueil.
    await tap(tester, find.text('Accueil'));
    expect(find.text('Mes playlists'), findsOneWidget);
    expect(find.text('Je prépare'), findsOneWidget);
    await capture(tester, 'accueil-playlists');
    await tester.tap(find.byTooltip('Menu').last);
    await tester.pumpAndSettle();
    expect(find.text('Téléchargements'), findsOneWidget);
    await capture(tester, 'menu');
    await tester.tapAt(const Offset(10, 600));
    await tester.pumpAndSettle();
    // Elle est aussi dans la bibliothèque.
    await tap(tester, find.text('Bibliothèque'));
    await tester.tap(find.text('Playlists').first);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Options pour Je prépare'));
    await tap(tester, find.text('Supprimer la liste'));
    await tap(tester, find.text('Supprimer'));
    expect(server.lists, isEmpty);
    expect(find.textContaining('Aucune playlist'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('depuis un chant : cocher, décocher, et refus du serveur', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Ajouter à une liste'));
    await tap(tester, find.text('Nouvelle liste'));
    await tap(tester, find.text('Un événement'));
    // Un choriste ne peut pas montrer sa liste à tous.
    expect(find.text('Partager avec tous les membres'), findsNothing);
    await write(tester, 'Nom', 'Concert');
    // La date se choisit dans un calendrier en français, et peut s'effacer.
    final now = DateTime.now();
    final month = DateTime(now.year, now.month + 1);
    Future<void> pick() async {
      await tap(tester, find.text('Choisir un jour'));
      await tap(tester, find.byTooltip('Mois suivant'));
      await tap(tester, find.text('15'));
      await capture(tester, 'calendrier');
      await tap(tester, find.text('Choisir'));
    }

    await pick();
    await tap(tester, find.byTooltip('Effacer la date'));
    await pick();
    final day = DateTime(month.year, month.month, 15);
    expect(find.text(writeDay(day)), findsOneWidget);
    await capture(tester, 'activite-date');
    await tap(tester, find.text('Créer'));
    final made = server.lists.single;
    expect((made['date'], made['kind']), (dayCode(day), 'ACTIVITY'));
    expect(made['works'], ['w1']);
    expect(made['is_shared'], false);
    await tap(tester, find.text('Ajouter à une liste'));
    expect(find.text('Événement · ${writeDay(day)}'), findsOneWidget);
    await capture(tester, 'chant-listes');
    await tap(tester, find.text('Concert'));
    expect(tester.widget<SongMark>(find.byType(SongMark)).present, isFalse);
    expect(made['works'], ['w1']); // pas encore validé
    // Un refus se dit, et la liste revient comme avant.
    final path = 'DELETE lists/${made['id']}/works/w1/';
    final accept = server.routes[path]!;
    server.routes[path] = (_) => (400, ['Refusé.']);
    await tap(tester, find.text('Valider'));
    expect(find.text('Refusé.'), findsOneWidget);
    expect(made['works'], ['w1']);
    server.routes[path] = accept;
    await tap(tester, find.text('Valider'));
    expect(made['works'], isEmpty);
    expect(find.text('Listes mises à jour.'), findsOneWidget);
    expect(find.byType(SongMark), findsNothing);
  });

  testWidgets('activité partagée : lisible par tous, même hors ligne', (
    tester,
  ) async {
    server.share({
      'id': 'c1',
      'kind': 'ACTIVITY',
      'title': 'Concert de janvier',
      'date': '2027-01-03',
      'is_shared': true,
      'owner': 'Jean Mukendi',
      'mine': false,
      'works': ['w2', 'retiré'],
    });
    final folder = Directory.systemTemp.createTempSync('lists');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/s.sqlite');
    Future<void> look() async {
      await tap(tester, find.text('Bibliothèque'));
      await tap(tester, find.text('Playlists'));
      await tap(tester, find.text('Événements'));
      expect(
        find.text('1 chant · 3 janvier 2027 · par Jean Mukendi'),
        findsOneWidget,
      );
      expect(find.byTooltip('Options pour Concert de janvier'), findsNothing);
      await tap(tester, find.text('Concert de janvier'));
      expect(find.text('Chantez au Seigneur'), findsWidgets);
      expect(find.text('Ajouter des chants'), findsNothing);
      expect(find.text('Ranger'), findsNothing);
    }

    await start(tester, memory: NativeDatabase(file));
    await look();
    await capture(tester, 'activite');
    await tester.pumpWidget(const SizedBox());
    server.offline = true;
    await start(tester, memory: NativeDatabase(file));
    await look();
  });

  testWidgets('un dirigeant montre son activité à tous', (tester) async {
    server.me = member({'role': 'DIRIGEANT'});
    await start(tester);
    await tap(tester, find.text('Playlists'));
    await tap(tester, find.text('Événements'));
    await tap(tester, find.text('Nouvel événement'));
    await write(tester, 'Nom', 'Répétition');
    await tap(tester, find.byType(Switch));
    await capture(tester, 'activite-nouvelle');
    await tap(tester, find.text('Créer'));
    expect(server.lists.single['is_shared'], true);
    expect(find.text('Événement · partagé avec tous'), findsOneWidget);
  });

  testWidgets('une longue playlist s’ouvre sur le chant en cours', (
    tester,
  ) async {
    server = Backend([
      for (var i = 10; i < 30; i++) song(id: 'w$i', title: 'Chant $i'),
    ])..hearts();
    for (var i = 29; i >= 10; i--) {
      server._love('w$i', true);
    }
    await start(tester);
    await tap(tester, find.text('Favoris'));
    expect(find.text('Chant 10').last.hitTestable(), findsOneWidget);
    await tap(tester, find.text('Chant 28'));
    await tap(tester, find.byTooltip('Écouter Alto'));
    await tap(tester, find.byTooltip('Réduire le lecteur'));
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Favoris'));
    final page = find.byType(ListPage);
    Finder shown(String text) =>
        find.descendant(of: page, matching: find.text(text)).hitTestable();
    // Sa ligne, et le petit lecteur.
    expect(shown('Chant 28'), findsNWidgets(2));
    expect(shown('En lecture'), findsOneWidget);
    expect(shown('Chant 10'), findsNothing);
    await capture(tester, 'playlist-en-lecture');
  });

  testWidgets('favoris : le cœur, la page, et sans réseau', (tester) async {
    server.hearts();
    await start(tester);
    await tap(tester, find.text('Source de vie'));
    await tap(tester, find.byTooltip('Ajouter aux favoris'));
    expect(find.byTooltip('Retirer des favoris'), findsOneWidget);
    await capture(tester, 'favori-chant');
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.byTooltip('Ajouter aux favoris'));
    expect(server.lists.single['works'], ['w1', 'w3']);
    server.offline = true;
    await tap(tester, find.byTooltip('Retirer des favoris'));
    // Le cœur change tout de suite, et le serveur l'apprend au retour du réseau.
    expect(find.byTooltip('Ajouter aux favoris'), findsOneWidget);
    expect(server.lists.single['works'], ['w1', 'w3']);
    server.offline = false;
    await comeBack(tester);
    expect(server.lists.single['works'], ['w3']);
    await tap(tester, find.byTooltip('Ajouter aux favoris'));
    await tap(tester, find.text('Ajouter à une liste'));
    expect(find.text('Aucune liste pour le moment.'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Retour'));
    await capture(tester, 'favoris-accueil');
    await tap(tester, find.text('Favoris'));
    expect(find.text('2 chants'), findsOneWidget);
    expect(find.text('Ranger'), findsNothing);
    await capture(tester, 'favoris');
    await tap(tester, find.byTooltip('Retirer des favoris').first);
    await tap(tester, find.byTooltip('Retirer des favoris'));
    expect(find.textContaining('Touche le cœur'), findsOneWidget);
    expect(server.lists.single['works'], isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tout sans réseau, l’application fermée, puis tout part', (
    tester,
  ) async {
    server.hearts();
    final folder = Directory.systemTemp.createTempSync('lists');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/s.sqlite');
    await start(tester, memory: NativeDatabase(file));
    server.offline = true;
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.byTooltip('Ajouter aux favoris'));
    await tap(tester, find.text('Ajouter à une liste'));
    await tap(tester, find.text('Nouvelle liste'));
    await tap(tester, find.text('Un événement'));
    await write(tester, 'Nom', 'Culte');
    await tap(tester, find.text('Créer'));
    await tester.pumpWidget(const SizedBox());
    // Rouverte toujours sans réseau : tout est là.
    await start(tester, memory: NativeDatabase(file));
    expect(find.text('Culte'), findsOneWidget);
    expect(server.lists, isEmpty);
    server.offline = false;
    await comeBack(tester);
    final [culte, favorites] = server.lists;
    expect(culte['title'], 'Culte');
    expect(culte['works'], ['w1']);
    expect(favorites['works'], ['w1']);
    await comeBack(tester);
    expect(server.lists, hasLength(2));
    expect(find.text('Culte'), findsOneWidget);
  });

  testWidgets('sans compte : on propose la connexion', (tester) async {
    await start(tester, account: false);
    await tap(tester, find.text('Grâce infinie'));
    expect(find.byTooltip('Changer l’image'), findsNothing);
    await tap(tester, find.text('Ajouter à une liste'));
    expect(find.text('Mot de passe'), findsOneWidget);
    expect(server.paths, isNot(contains('GET lists/')));
  });

  testWidgets('grands caractères : rien ne déborde', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    server.me = member({'role': 'DIRIGEANT'});
    await start(tester, size: const Size(320, 640));
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Ajouter à une liste'));
    await tap(tester, find.text('Nouvelle liste'));
    await tap(tester, find.text('Un événement'));
    await write(tester, 'Nom', 'Répétition générale du concert');
    await tap(tester, find.text('Créer'));
    await tap(tester, find.text('Ajouter à une liste'));
    await tester.tapAt(const Offset(10, 20));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Bibliothèque'));
    await tap(tester, find.text('Playlists'));
    await tap(tester, find.text('Événements'));
    await tap(tester, find.text('Répétition générale du concert'));
    await tap(tester, find.text('Ranger'));
    await capture(tester, 'liste-gros');
    expect(tester.takeException(), isNull);
  });

  testWidgets('paroles : ma version, même hors ligne, puis celle de tous', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Lire les paroles'));
    server.offline = true;
    await tap(tester, find.text('Corriger les paroles'));
    expect(find.text('Enregistrer pour tous'), findsNothing);
    await write(tester, 'Paroles', 'Mes mots à moi');
    await capture(tester, 'paroles-corriger');
    await tap(tester, find.text('Enregistrer'));
    expect(find.text('Mes mots à moi'), findsOneWidget);
    expect(server.copies, isEmpty);
    await capture(tester, 'paroles-ma-version');
    await tap(tester, find.text('Version officielle'));
    expect(find.text('Mes mots à moi'), findsNothing);
    // Le réseau revient : la correction part toute seule.
    server.offline = false;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(server.copies['v1']!['text'], 'Mes mots à moi');
    await tap(tester, find.text('Ma version'));
    await tap(tester, find.text('Supprimer ma version'));
    expect(server.copies, isEmpty);
    expect(find.text('Ma version'), findsNothing);
  });

  testWidgets('chant sans paroles : j’ajoute les miennes, même hors ligne', (
    tester,
  ) async {
    server.works[0] = song(resources: [resource('r1', 'AUDIO', voice: 'A')]);
    await start(tester);
    await tap(tester, find.text('Grâce infinie'));
    server.offline = true;
    await tap(tester, find.text('Ajouter des paroles'));
    await tap(tester, find.text('Enregistrer'));
    expect(find.text('À remplir.'), findsOneWidget);
    await write(tester, 'Paroles', 'Je les ai écrites');
    await tap(tester, find.text('Enregistrer'));
    expect(find.text('1 couplet · ma version'), findsOneWidget);
    await capture(tester, 'paroles-ajoutees');
    await tap(tester, find.text('Lire les paroles'));
    expect(find.text('Je les ai écrites'), findsOneWidget);
    expect(find.text('Version officielle'), findsNothing);
    await tap(tester, find.text('Supprimer ma version'));
    expect(find.text('Ajouter des paroles'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chant sans paroles : un dirigeant les ajoute pour tous', (
    tester,
  ) async {
    final audio = resource('r1', 'AUDIO', voice: 'A');
    server
      ..me = member({'role': 'DIRIGEANT'})
      ..works[0] = song(resources: [audio]);
    final keys = <String>[];
    var cut = true;
    server.routes['POST contributions/'] = (request) {
      keys.add(request.headers['Idempotency-Key']!);
      final body = utf8.decode(request.bodyBytes);
      expect(body, allOf(contains('LYRICS'), contains('Pour nous tous')));
      if (cut) return (503, <String, Object>{});
      server.works[0] = song(
        resources: [
          audio,
          resource('r2', 'LYRICS', text: 'Pour nous tous'),
        ],
      );
      return (
        201,
        {
          'work': 'w1',
          'resource': {'version': 'v1'},
        },
      );
    };
    await start(tester);
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Ajouter des paroles'));
    await write(tester, 'Paroles', 'Pour nous tous');
    await capture(tester, 'paroles-pour-tous');
    await tap(tester, find.text('Enregistrer pour tous'));
    expect(find.text('Enregistrer pour tous'), findsOneWidget);
    cut = false;
    server.offline = true;
    await tap(tester, find.text('Enregistrer pour tous'));
    expect(find.textContaining('Enregistré.'), findsOneWidget);
    expect(keys, hasLength(1));
    // Le réseau revient : elles partent seules.
    server.offline = false;
    await tester.pump(const Duration(seconds: 61));
    await tester.pumpAndSettle();
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1));
    expect(server.copies, isEmpty);
    await tap(tester, find.text('Lire les paroles'));
    expect(find.text('Pour nous tous'), findsOneWidget);
  });

  testWidgets('paroles : la personne qui a posté corrige pour tous', (
    tester,
  ) async {
    server
      ..me = member({'role': 'DIRIGEANT'})
      ..editable = ['r2'];
    Map<String, dynamic>? sent;
    server.routes['PATCH resources/r2/'] = (request) {
      sent = Backend.body(request);
      return (200, <String, Object>{});
    };
    await start(tester);
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.text('Lire les paroles'));
    await tap(tester, find.text('Corriger les paroles'));
    await write(tester, 'Paroles', 'Pour tous');
    // Quitter par erreur ne perd rien.
    await tap(tester, find.byTooltip('Retour'));
    await tap(tester, find.text('Continuer'));
    await tap(tester, find.text('Enregistrer pour tous'));
    expect(sent!['text'], 'Pour tous');
    expect(server.copies, isEmpty);
    expect(find.text('Corriger les paroles'), findsOneWidget);
  });

  testWidgets('administrateur : voir, reprendre et supprimer', (tester) async {
    server.me = member({'role': 'ADMIN'});
    final done = <String>[];
    server.routes.addAll({
      'GET lyrics/edits/': (_) => (
        200,
        {
          'next': null,
          'results': [
            {
              'id': 'e1',
              'title': 'Grâce infinie',
              'member': 'Jean Mukendi',
              'created_at': '2026-12-29T08:00:00Z',
              'before': {'text': 'Avant'},
              'after': {'text': 'Après'},
              'is_current': true,
            },
          ],
        },
      ),
      'GET lyrics/copies/': (_) => (
        200,
        {
          'next': null,
          'results': [
            {
              'id': 'k1',
              'version': 'v1',
              'title': 'Source de vie',
              'member': 'Ruth Ilunga',
              'updated_at': '2026-12-29T08:00:00Z',
              'text': 'Version de Ruth',
              'translation': '',
              'original': 'Texte de tous',
              'original_translation': '',
            },
          ],
        },
      ),
      for (final call in [
        'POST lyrics/edits/e1/undo/',
        'POST lyrics/copies/k1/publish/',
        'PATCH lyrics/copies/k1/',
        'DELETE lyrics/copies/k1/',
      ])
        call: (_) {
          done.add(call);
          return (200, <String, Object>{});
        },
    });
    await start(tester);
    await openMenu(tester, 'Paramètres');
    await tap(tester, find.text('Paroles corrigées'));
    await capture(tester, 'corrections');
    await tap(tester, find.text('Grâce infinie'));
    expect(find.text('Avant'), findsOneWidget);
    expect(find.text('Après'), findsOneWidget);
    await tap(tester, find.text('Annuler cette correction'));
    await tap(tester, find.text('Versions personnelles'));
    await tap(tester, find.text('Source de vie'));
    expect(find.text('Texte de tous'), findsOneWidget);
    await capture(tester, 'correction-membre');
    await tap(tester, find.text('Publier pour tous'));
    await tap(tester, find.text('Source de vie'));
    await tap(tester, find.text('Modifier'));
    await write(tester, 'Paroles', 'Revu');
    await tap(tester, find.text('Enregistrer'));
    await tap(tester, find.text('Source de vie'));
    await tap(tester, find.text('Supprimer'));
    await tap(tester, find.text('Supprimer'));
    expect(done, [
      'POST lyrics/edits/e1/undo/',
      'POST lyrics/copies/k1/publish/',
      'PATCH lyrics/copies/k1/',
      'DELETE lyrics/copies/k1/',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('image : celle du serveur, et un dirigeant la change', (
    tester,
  ) async {
    server
      ..me = member({'role': 'DIRIGEANT'})
      ..works.first['cover'] = '/api/v1/works/w1/cover/?v=abc';
    var asked = 0;
    server.routes['GET works/w1/cover/'] = (_) {
      asked++;
      return (200, onePixel);
    };
    http.Request? sent;
    server.routes['PUT works/w1/cover/edit/'] = (request) {
      sent = request;
      return (204, null);
    };
    var picked = false;
    await startApp(
      tester,
      server,
      MemoryStore({
        'intro_seen': '1',
        'refresh_token': 'r',
        'member': jsonEncode(server.me),
      }),
      picture: () async => picked ? onePixel : null,
    );
    expect(asked, 1);
    expect(find.byType(Image), findsWidgets);
    await tap(tester, find.text('Grâce infinie'));
    await tap(tester, find.byTooltip('Changer l’image'));
    await capture(tester, 'image');
    await tap(tester, find.text('Choisir une photo')); // et renonce
    expect(sent, isNull);
    picked = true;
    await tap(tester, find.text('Choisir une photo'));
    expect(sent, isNull); // on voit la photo avant de valider
    await capture(tester, 'image-choisie');
    await tap(tester, find.text('Valider'));
    expect(sent!.headers['content-type'], startsWith('multipart/form-data'));
    expect(find.text('Image mise à jour.'), findsOneWidget);
  });

  test('dates : lecture et ordre des activités', () {
    expect(dayCode(DateTime(2027, 1, 3)), '2027-01-03');
    expect(writeDay(DateTime(2027, 1)), '1er janvier 2027');
    SongList at(String id, String? date) => SongList({'id': id, 'date': date});
    expect(
      byDate([
        at('passé', '2026-12-01'),
        at('sans', null),
        at('loin', '2027-03-01'),
        at('demain', '2026-12-30'),
        at('aujourd’hui', '2026-12-29'),
      ], DateTime(2026, 12, 29, 18)).map((list) => list.id),
      ['aujourd’hui', 'demain', 'loin', 'sans', 'passé'],
    );
  });

  test('listes gardées : une ligne par membre', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await database.keepSheet('lists:a', '1');
    await database.keepSheet('lists:a', '2');
    expect(await database.readSheet('lists:a'), '2');
    expect(await database.readSheet('lists:b'), isNull);
  });
}
