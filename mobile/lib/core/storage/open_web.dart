import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

/// Dans un navigateur, avec les deux fichiers fournis par Drift dans web/.
QueryExecutor openDatabase() => DatabaseConnection.delayed(_open());

Future<DatabaseConnection> _open() async {
  final found = await WasmDatabase.probe(
    databaseName: 'songs',
    sqlite3Uri: Uri.base.resolve('sqlite3.wasm'),
    driftWorkerUri: Uri.base.resolve('drift_worker.js'),
  );
  const shared = WasmStorageImplementation.sharedIndexedDb;
  if (found.availableStorages.contains(shared)) {
    // Partagé entre les onglets. Certains navigateurs l'annoncent puis le
    // refusent : on l'essaie d'abord sur une base vide.
    final trial = await found.open(shared, 'essai');
    try {
      await trial.executor.ensureOpen(_Trial());
      return await found.open(shared, 'songs');
    } on Object {
      // Refusé : la base reste propre à cet onglet.
    }
  }
  return found.open(WasmStorageImplementation.unsafeIndexedDb, 'songs');
}

class _Trial extends QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) =>
      Future.value();
}
