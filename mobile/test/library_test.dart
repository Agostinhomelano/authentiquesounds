import 'dart:convert';
import 'dart:io';

import 'package:authentic_sounds/core/api.dart';
import 'package:authentic_sounds/core/storage/database.dart';
import 'package:authentic_sounds/core/text.dart';
import 'package:authentic_sounds/features/library/models.dart';
import 'package:authentic_sounds/features/library/repository.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages, fourni par Drift
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'helpers.dart';

const everything = (
  search: '',
  kind: null,
  voice: null,
  category: null,
  recent: false,
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late FakeServer server;
  late AppDatabase database;
  late LibraryRepository library;
  late List<Map<String, dynamic>> answers;
  var changed = 0;

  setUp(() {
    changed = 0;
    answers = [];
    server = FakeServer({
      'GET works/changes/': (_) =>
          answers.isEmpty ? (500, null) : (200, answers.removeAt(0)),
      'GET categories/': (_) => (
        200,
        [
          {'id': 'k1', 'label': 'Cantiques'},
          {'id': 'k2', 'label': 'Secrète', 'is_hidden': true},
        ],
      ),
    });
    database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    library = LibraryRepository(
      ApiClient(server.client, MemoryStore()),
      database,
    );
  });

  Future<void> receive(List<Map<String, dynamic>> next) async {
    answers = next;
    await library.update(() => changed++);
  }

  Future<List<String>> titles([WorkQuery query = everything]) async => [
    for (final work in (await library.works(query)).works) work.title,
  ];
  List<String?> asked() => [
    for (final call in server.calls)
      if (call.url.path.endsWith('changes/')) call.url.queryParameters['since'],
  ];

  test(
    'demande seulement la suite, et ne prévient que s’il y a du neuf',
    () async {
      await receive([
        changes([song()], seq: 4),
      ]);
      expect(changed, 2); // les chants, puis les catégories
      await receive([changes([], seq: 4)]);
      expect(changed, 2);
      await receive([
        changes([song(title: 'Grâce sans fin')], seq: 5),
      ]);
      expect(asked(), ['0', '4', '4']);
      expect(await titles(), ['Grâce sans fin']);
      expect(
        [for (final c in await library.categories()) c.label],
        ['Cantiques'],
      );
    },
  );

  test('un serveur encore vide compte comme déjà vu', () async {
    expect(await library.lastChange(), null);
    await receive([changes([], seq: 0)]);
    expect(await library.lastChange(), 0);
  });

  test('coupée au milieu, la mise à jour reprend où elle en était', () async {
    await expectLater(
      receive([
        changes([song()], seq: 100, more: true),
      ]),
      throwsA(isA<ApiException>()),
    );
    expect(await titles(), ['Grâce infinie']);
    await receive([
      changes([song(id: 'w2', title: 'Alléluia')], seq: 101),
    ]);
    expect(asked(), ['0', '100', '100']);
    expect(await titles(), ['Alléluia', 'Grâce infinie']);
  });

  test('chant retiré, puis catalogue recommencé', () async {
    await receive([
      changes([song(), song(id: 'w2', title: 'Alléluia')], seq: 9),
    ]);
    await receive([
      changes([], seq: 10, removed: ['w1', 'inconnu']),
    ]);
    expect(await titles(), ['Alléluia']);
    expect(await library.work('w1'), null);
    await receive([
      changes([song(id: 'w3', title: 'Neuf')], seq: 1, reset: true),
    ]);
    expect(await titles(), ['Neuf']);
    expect(await library.lastChange(), 1);
  });

  test(
    'un autre serveur remplace tout, mais seulement une fois joint',
    () async {
      await receive([
        changes([song()], seq: 9),
      ]);
      await database
          .update(database.syncStates)
          .write(const SyncStatesCompanion(server: Value('http://ancien')));
      expect(await library.lastChange(), null);
      await expectLater(receive([]), throwsA(isA<ApiException>()));
      expect(await titles(), ['Grâce infinie']);
      await receive([
        changes([song(id: 'w8', title: 'Vrai chant')], seq: 50),
      ]);
      expect(asked().last, '0');
      expect(await titles(), ['Vrai chant']);
    },
  );

  test('recherche et filtres comme sur le serveur', () async {
    await receive([
      changes([
        song(id: 'w1'),
        {
          ...song(
            id: 'w2',
            title: 'Alléluia, grâce !',
            resources: [
              resource('a', 'AUDIO', voice: 'S'),
              resource('b', 'SCORE', voice: 'B'),
            ],
          ),
          'aliases': ['Hosanna'],
          'category': 'Louanges',
        },
        song(
          id: 'w3',
          title: 'Écoute 100_%',
          resources: [resource('c', 'AUDIO')],
        ),
      ]),
    ]);
    Future<List<String>> ask({
      String search = '',
      String? kind,
      String? voice,
      String? category,
      bool recent = false,
    }) => titles((
      search: search,
      kind: kind,
      voice: voice,
      category: category,
      recent: recent,
    ));
    const grace = 'Grâce infinie',
        all = 'Alléluia, grâce !',
        ears = 'Écoute 100_%';
    expect(await ask(), [all, ears, grace]);
    expect(await ask(recent: true), [ears, all, grace]);
    // Le titre qui commence par le mot passe devant.
    expect(await ask(search: 'GRACE'), [grace, all]);
    expect(await ask(search: 'melodie infinie'), [grace]);
    expect(await ask(search: 'trouvé chante'), [grace]);
    expect(await ask(search: 'hosanna'), [all]);
    expect(await ask(search: '100_'), [ears]);
    expect(await ask(search: '%'), hasLength(3)); // aucun mot, comme Django
    expect(await ask(search: "' OR 1=1"), isEmpty);
    expect(await ask(kind: 'AUDIO', voice: 'S'), [all]);
    expect(await ask(kind: 'AUDIO', voice: 'B'), isEmpty);
    expect(await ask(voice: 'B'), [all]);
    expect(await ask(kind: 'LYRICS'), [grace]);
    expect(await ask(category: 'k1'), [ears, grace]);
    expect(await ask(category: 'disparue'), isEmpty);
    final page = await library.works(everything, from: 1, count: 1);
    expect((page.works.single.title, page.total), (ears, 3));
  });

  test('Soprano trouve Soprano 1, mais pas l’inverse', () async {
    await receive([
      changes([
        song(resources: [resource('a', 'AUDIO', voice: 'S1')]),
        song(
          id: 'w2',
          title: 'Alléluia',
          resources: [resource('b', 'AUDIO', voice: 'S')],
        ),
      ]),
    ]);
    Future<List<String>> voice(String code) => titles((
      search: '',
      kind: 'AUDIO',
      voice: code,
      category: null,
      recent: false,
    ));
    expect(await voice('S'), ['Alléluia', 'Grâce infinie']);
    expect(await voice('S1'), ['Grâce infinie']);
  });

  test('voix à montrer : les divisions remplacent la voix absente', () {
    List<String> shown(List<String?> voices) => [
      for (final voice in WorkDetail.fromJson(
        song(
          resources: [
            for (final code in voices) resource('$code', 'AUDIO', voice: code),
          ],
        ),
      ).versions.single.voices)
        voice.name,
    ];
    expect(shown([]), ['Complet', 'Soprano', 'Alto', 'Ténor', 'Basse']);
    expect(shown(['S2', 'S1', 'A']), [
      'Complet', 'Soprano 1', 'Soprano 2', 'Alto', 'Ténor', 'Basse', //
    ]);
    expect(shown(['S', 'S1']).take(3), ['Complet', 'Soprano', 'Soprano 1']);
  });

  test(
    'mise à jour de l’application : la mémoire d’avant reste lisible',
    () async {
      final folder = Directory.systemTemp.createTempSync('songs');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/s.sqlite');
      final old = song(resources: [resource('a', 'AUDIO', voice: 'A')]);
      ((old['versions'] as List).first['resources'] as List).first
        ..remove('voice_label')
        ..remove('voice_family')
        ..remove('voice_position');
      sqlite3.open(file.path)
        ..execute('''
        CREATE TABLE songs (id TEXT NOT NULL PRIMARY KEY, title_key TEXT NOT NULL,
          category TEXT, words TEXT NOT NULL, marks TEXT NOT NULL, sheet TEXT NOT NULL);
        CREATE TABLE categories (id TEXT NOT NULL PRIMARY KEY, label TEXT NOT NULL,
          position INTEGER NOT NULL);
        CREATE TABLE sync_states (server TEXT NOT NULL PRIMARY KEY, seq INTEGER NOT NULL);
        PRAGMA user_version = 1;
      ''')
        ..execute('INSERT INTO sync_states VALUES (?, 7)', [apiUrl])
        ..execute(
          "INSERT INTO songs VALUES ('w1','grace infinie',NULL,'','',?)",
          [jsonEncode(old)],
        )
        ..close();
      final upgraded = AppDatabase(NativeDatabase(file));
      addTearDown(upgraded.close);
      final library = LibraryRepository(
        ApiClient(server.client, MemoryStore()),
        upgraded,
      );
      expect(await library.lastChange(), 0); // tout sera redemandé
      final work = (await library.work('w1'))!;
      expect(work.versions.single.resources.single.part.name, 'Alto');
      expect(await upgraded.select(upgraded.downloads).get(), isEmpty);
    },
  );

  test('les mots sont simplifiés comme sur le serveur', () {
    for (final (text, plain) in [
      ('  Grâce  Infinie ! ', 'grace infinie'),
      ('CŒUR\n\nœuvre', 'coeur oeuvre'),
      ('Nzámbe Nkóló, ɛlɔ́kɔ', 'nzambe nkolo ɛlɔkɔ'),
      ('E\u0301glise d’aujourd’hui', 'eglise d aujourd hui'),
    ]) {
      expect(normalize(text), plain);
    }
  });
}
