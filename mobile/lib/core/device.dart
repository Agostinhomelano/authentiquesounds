import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

enum Network { wifi, mobile, none }

/// Un fichier choisi, copié dans le dossier temporaire de l'application.
typedef PickedFile = ({String path, String name, int size});

/// Ce que l'application demande au téléphone (voir DevicePlugin.kt).
/// Les tests le remplacent par un faux.
class Device {
  const Device();

  static const _space = MethodChannel('authentic_sounds/space');
  static const _pdf = MethodChannel('authentic_sounds/pdf');
  static const _app = MethodChannel('authentic_sounds/app');
  static const _network = EventChannel('authentic_sounds/network');

  /// Dans Chrome, il n'y a pas de fichiers : rien ne se télécharge.
  bool get canStore => !kIsWeb;

  /// Le réseau actuel tout de suite, puis chaque changement.
  Stream<Network> get network => kIsWeb
      ? Stream.value(Network.wifi)
      : _network.receiveBroadcastStream().map(
          (name) => Network.values.byName(name as String),
        );

  /// Octets libres sur le téléphone.
  Future<int> freeSpace() async => (await _space.invokeMethod<int>('free'))!;

  /// Nombre de pages d'un PDF, lu par Android lui-même.
  Future<int> pdfPages(String path) async =>
      (await _pdf.invokeMethod<int>('pages', {'path': path}))!;

  /// Une page dessinée à cette largeur, en JPEG.
  Future<Uint8List> pdfPicture(String path, int page, int width) async =>
      (await _pdf.invokeMethod<Uint8List>('picture', {
        'path': path,
        'page': page,
        'width': width,
      }))!;

  /// Copie un fichier dans les Téléchargements du téléphone. Faux si cet
  /// Android, trop ancien, a ouvert le partage à la place.
  Future<bool> save(String path, String name, String mime) async => (await _pdf
      .invokeMethod<bool>('save', {'path': path, 'name': name, 'mime': mime}))!;

  /// Laisse choisir des fichiers dans le téléphone. Vide si on renonce.
  Future<List<PickedFile>> pick(List<String> mimes, {bool many = false}) async {
    final found = await _app.invokeListMethod<Map<Object?, Object?>>('pick', {
      'mimes': mimes,
      'many': many,
    });
    return [
      for (final file in found ?? const <Map<Object?, Object?>>[])
        (
          path: file['path']! as String,
          name: file['name']! as String,
          size: file['size']! as int,
        ),
    ];
  }

  /// La version installée. `build` augmente à chaque version publiée.
  Future<({String name, int build})> version() async {
    final info = (await _app.invokeMapMethod<String, Object?>('version'))!;
    return (name: info['name']! as String, build: info['build']! as int);
  }

  /// Ouvre l'installateur d'Android, qui demande son accord à l'usager.
  Future<void> install(String path) =>
      _app.invokeMethod<void>('install', {'path': path});

  /// Où attend une mise à jour. Android peut vider ce dossier.
  Future<Directory> updates() async =>
      Directory('${(await getTemporaryDirectory()).path}/updates')
          .create(recursive: true);

  /// Dossier privé : les chants gardés n'apparaissent pas dans les autres
  /// applications.
  Future<Directory> folder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/downloads')
          .create(recursive: true);
}

final deviceProvider = Provider((ref) => const Device());

/// Une seule écoute pour toute l'application : Android n'a qu'un canal.
final networkProvider = StreamProvider(
  (ref) => ref.watch(deviceProvider).network,
);
