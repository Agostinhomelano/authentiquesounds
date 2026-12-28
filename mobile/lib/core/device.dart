import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

enum Network { wifi, mobile, none }

/// Ce que l'application demande au téléphone (voir DevicePlugin.kt).
/// Les tests le remplacent par un faux.
class Device {
  const Device();

  static const _space = MethodChannel('authentic_sounds/space');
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
