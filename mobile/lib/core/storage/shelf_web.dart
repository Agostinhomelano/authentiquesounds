import 'dart:async';
import 'dart:io' show FileSystemException;
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../device.dart';
import 'shelf.dart';

Future<Shelf> openShelf(Device device) => BrowserShelf.open();

/// Les chants gardés dans l'espace que le navigateur réserve au site. Ils ne
/// sont pas visibles dans les dossiers de l'appareil.
class BrowserShelf implements Shelf {
  BrowserShelf._(this._cache, this._sizes);

  /// Le nom est aussi connu de site/sw.js, qui n'efface jamais cette réserve.
  static const _store = 'chants';
  static const _size = 'x-size';

  final web.Cache _cache;
  final Map<String, int> _sizes;

  /// Un fichier incomplet reste en mémoire le temps de la visite.
  final _parts = <String, _MemoryArriving>{};
  final _addresses = <String, Uri>{};
  bool _asked = false;

  static Future<BrowserShelf> open() async {
    final cache = await web.window.caches.open(_store).toDart;
    final sizes = <String, int>{};
    for (final request in (await cache.keys().toDart).toDart) {
      final found = await cache.match(request).toDart;
      final size = int.tryParse(found?.headers.get(_size) ?? '');
      if (size != null) sizes[Uri.parse(request.url).pathSegments.last] = size;
    }
    return BrowserShelf._(cache, sizes);
  }

  static JSString _key(String name) => '/kept/$name'.toJS;

  @override
  Iterable<String> get names => [..._sizes.keys, ..._parts.keys];

  @override
  int? sizeOf(String name) => _sizes[name];

  @override
  Arriving part(String name) => _parts[name] ??= _MemoryArriving();

  @override
  Future<void> settle(String name) async {
    final part = _parts[name]!;
    final file = part.whole();
    try {
      await _cache
          .put(
            _key(name),
            web.Response(
              file,
              web.ResponseInit(
                headers:
                    <String, String>{
                          _size: '${part.length}',
                          'content-type': file.type,
                        }.jsify()!
                        as JSObject,
              ),
            ),
          )
          .toDart;
    } on Object {
      throw const FileSystemException('Espace plein');
    }
    _sizes[name] = part.length;
    _parts.remove(name);
    if (!_asked) {
      // Sans cet accord, un navigateur à court de place peut tout effacer.
      _asked = true;
      unawaited(
        web.window.navigator.storage
            .persist()
            .toDart
            .then((_) {})
            .catchError((_) {}),
      );
    }
  }

  @override
  void drop(String name) {
    if (_sizes.remove(name) == null) return;
    if (_addresses.remove(name) case final address?) {
      web.URL.revokeObjectURL('$address');
    }
    unawaited(_cache.delete(_key(name)).toDart);
  }

  @override
  void dropPart(String name) => _parts.remove(name);

  @override
  Future<Uri> address(String name) async {
    if (_addresses[name] case final address?) return address;
    final found = await _cache.match(_key(name)).toDart;
    if (found == null) throw const FileSystemException('Fichier absent');
    final file = await found.blob().toDart;
    return _addresses[name] = Uri.parse(web.URL.createObjectURL(file));
  }
}

class _MemoryArriving implements Arriving {
  final _pieces = <Uint8List>[];

  @override
  int length = 0;

  @override
  void clear() {
    _pieces.clear();
    length = 0;
  }

  @override
  Future<void> open({required bool fresh}) async {
    if (fresh) clear();
  }

  @override
  Future<void> write(List<int> bytes) async {
    _pieces.add(Uint8List.fromList(bytes));
    length += bytes.length;
  }

  @override
  Future<void> close() async {}

  web.Blob whole() => web.Blob(
    [for (final piece in _pieces) piece.toJS].toJS,
    web.BlobPropertyBag(type: _type),
  );

  /// Safari ne lit un fichier gardé que s'il en connaît le format.
  String get _type {
    final start = String.fromCharCodes(_pieces.first.take(12));
    if (start.startsWith('RIFF')) return 'audio/wav';
    return start.length >= 8 && start.substring(4, 8) == 'ftyp'
        ? 'audio/mp4'
        : 'audio/mpeg';
  }

  @override
  Future<String> fingerprint() async {
    final bytes = await whole().arrayBuffer().toDart;
    final digest = await web.window.crypto.subtle
        .digest('SHA-256'.toJS, bytes)
        .toDart;
    return [
      for (final byte in (digest! as JSArrayBuffer).toDart.asUint8List())
        byte.toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}
