import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'device.dart';

/// Ce que le navigateur accorde encore au site.
Future<int> browserSpace() async {
  try {
    final found = await web.window.navigator.storage.estimate().toDart;
    return found.quota - found.usage;
  } on Object {
    return 1000000000; // Il ne le dit pas : l'écriture échouera s'il manque.
  }
}

/// Un navigateur sait s'il est connecté, mais pas toujours par quel réseau.
Stream<Network> browserNetwork() {
  late final StreamController<Network> changes;
  void tell() =>
      changes.add(web.window.navigator.onLine ? Network.wifi : Network.none);
  final heard = ((web.Event _) => tell()).toJS;
  changes = StreamController(
    onListen: () {
      tell();
      web.window.addEventListener('online', heard);
      web.window.addEventListener('offline', heard);
    },
    onCancel: () {
      web.window.removeEventListener('online', heard);
      web.window.removeEventListener('offline', heard);
    },
  );
  return changes.stream;
}
