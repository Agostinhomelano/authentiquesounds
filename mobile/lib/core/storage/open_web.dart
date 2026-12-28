import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

/// Pour essayer dans Chrome, avec les deux fichiers fournis par Drift dans web/.
QueryExecutor openDatabase() => DatabaseConnection.delayed(
  Future(
    () async => (await WasmDatabase.open(
      databaseName: 'songs',
      sqlite3Uri: Uri.parse('/sqlite3.wasm'),
      driftWorkerUri: Uri.parse('/drift_worker.js'),
    )).resolvedExecutor,
  ),
);
