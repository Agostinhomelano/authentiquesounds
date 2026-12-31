import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;

/// Un fichier en train d'arriver, morceau par morceau.
abstract interface class Arriving {
  /// Octets déjà là.
  int get length;

  void clear();

  /// `fresh` : repart de zéro au lieu d'ajouter à la suite.
  Future<void> open({required bool fresh});
  Future<void> write(List<int> bytes);
  Future<void> close();

  /// SHA-256 de ce qui est arrivé.
  Future<String> fingerprint();
}

/// Où sont rangés les chants gardés pour écouter sans Internet : un dossier
/// privé sur Android, l'espace réservé au site dans un navigateur.
abstract interface class Shelf {
  /// Tout ce qui est rangé, fichiers incomplets compris.
  Iterable<String> get names;

  /// Taille d'un fichier entier, ou rien s'il n'est pas là.
  int? sizeOf(String name);

  Arriving part(String name);

  /// Le fichier est entier et contrôlé : il prend sa place définitive.
  Future<void> settle(String name);

  void drop(String name);
  void dropPart(String name);

  /// Ce que le lecteur ouvre.
  Future<Uri> address(String name);
}

class FileArriving implements Arriving {
  FileArriving(this.file);

  final File file;
  RandomAccessFile? _output;

  @override
  int get length => file.existsSync() ? file.lengthSync() : 0;

  @override
  void clear() => file.deleteSync();

  @override
  Future<void> open({required bool fresh}) async => _output = await file.open(
    mode: fresh ? FileMode.writeOnly : FileMode.writeOnlyAppend,
  );

  @override
  Future<void> write(List<int> bytes) => _output!.writeFrom(bytes);

  @override
  Future<void> close() async => _output?.close();

  @override
  Future<String> fingerprint() => _fingerprint(file.path);
}

/// Calculé à part, pour ne pas figer l'écran.
Future<String> _fingerprint(String path) => Isolate.run(
  () async => '${await crypto.sha256.bind(File(path).openRead()).first}',
);

class FolderShelf implements Shelf {
  const FolderShelf(this.folder);

  final Directory folder;

  File file(String name) => File('${folder.path}/$name');
  File _part(String name) => file('$name.part');

  @override
  Iterable<String> get names => folder.listSync().whereType<File>().map(
    (entry) => entry.uri.pathSegments.last.replaceFirst('.part', ''),
  );

  @override
  int? sizeOf(String name) =>
      file(name).existsSync() ? file(name).lengthSync() : null;

  @override
  Arriving part(String name) => FileArriving(_part(name));

  @override
  Future<void> settle(String name) => _part(name).rename(file(name).path);

  /// Reprend une copie déjà ouverte à l'écran, si elle existe.
  Future<void> borrow(String name, File viewed, int size) async {
    if (!_part(name).existsSync() &&
        viewed.existsSync() &&
        viewed.lengthSync() == size) {
      await viewed.copy(_part(name).path);
    }
  }

  @override
  void drop(String name) => _delete(file(name));

  @override
  void dropPart(String name) => _delete(_part(name));

  static void _delete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      // Encore ouvert : effacé à la prochaine ouverture de l'application.
    }
  }

  @override
  Future<Uri> address(String name) async => file(name).uri;
}
