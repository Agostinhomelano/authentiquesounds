import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'open_native.dart' if (dart.library.js_interop) 'open_web.dart';

part 'database.g.dart';

/// Un chant tel que le serveur l'a envoyé, avec de quoi le retrouver.
@DataClassName('SongRow')
class Songs extends Table {
  TextColumn get id => text()();
  TextColumn get titleKey => text()();
  TextColumn get category => text().nullable()();

  /// Titres, auteurs et paroles, sans accents ni ponctuation.
  TextColumn get words => text()();

  /// Ce qui existe : « AUDIO:A LYRICS:FULL », entouré d'espaces.
  TextColumn get marks => text()();

  /// Fiche complète en JSON, dans le format de l'API.
  TextColumn get sheet => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CategoryRow')
class Categories extends Table {
  TextColumn get id => text()();
  TextColumn get label => text()();
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Où en est la mise à jour : numéro du dernier changement, et de quel serveur.
@DataClassName('SyncRow')
class SyncStates extends Table {
  TextColumn get server => text()();
  IntColumn get seq => integer()();

  @override
  Set<Column> get primaryKey => {server};
}

/// Un fichier demandé pour le hors ligne. L'ordre d'ajout est l'ordre de la file.
@DataClassName('DownloadRow')
class Downloads extends Table {
  TextColumn get resource => text()();
  IntColumn get page => integer()();
  TextColumn get work => text()();
  TextColumn get url => text()();
  IntColumn get size => integer()();
  TextColumn get sha256 => text()();
  TextColumn get status => text()();
  TextColumn get problem => text().nullable()();

  @override
  Set<Column> get primaryKey => {resource, page};
}

@DataClassName('SettingRow')
class Settings extends Table {
  TextColumn get name => text()();
  IntColumn get value => integer()();

  @override
  Set<Column> get primaryKey => {name};
}

/// Listes et corrections d'un membre, en JSON, pour les lire sans réseau.
@DataClassName('KeptSheetRow')
class KeptSheets extends Table {
  TextColumn get name => text()();
  TextColumn get sheet => text()();

  @override
  Set<Column> get primaryKey => {name};
}

@DriftDatabase(
  tables: [Songs, Categories, SyncStates, Downloads, Settings, KeptSheets],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? openDatabase());

  Future<String?> readSheet(String name) =>
      (select(keptSheets)..where((row) => row.name.equals(name)))
          .map((row) => row.sheet)
          .getSingleOrNull();

  Future<void> keepSheet(String name, String sheet) =>
      into(keptSheets)
          .insertOnConflictUpdate(KeptSheetRow(name: name, sheet: sheet));

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.createTable(downloads);
        await migrator.createTable(settings);
        // Les anciennes fiches ignorent le nom des voix : on les redemande
        // toutes, sans les effacer pour qui est hors ligne.
        await update(syncStates)
            .write(const SyncStatesCompanion(seq: Value(0)));
      }
      if (from < 3) await migrator.createTable(keptSheets);
    },
  );
}

final databaseProvider = Provider((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});
