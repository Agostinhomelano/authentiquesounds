import 'dart:async';
import 'dart:io';

import 'api.dart';
import 'device.dart';
import 'storage/shelf.dart';

/// Un fichier en train d'arriver, qu'on peut arrêter net.
class FetchJob {
  bool stopped = false;
  Future<void> Function()? _onStop;

  void stop() {
    if (stopped) return;
    stopped = true;
    unawaited(_onStop?.call());
  }
}

/// Un serveur muet aussi longtemps est considéré comme coupé.
const _silence = Duration(seconds: 30);

/// L'empreinte annoncée avec le fichier, par Django ou par le lieu où il est rangé.
String _announced(Map<String, String> headers) =>
    headers['x-amz-meta-sha256'] ?? headers['etag'] ?? '';

/// Copie d'une partition ouverte sans être téléchargée, dans le dossier que le
/// téléphone vide tout seul quand il manque de place.
File viewedFile(String sha256) =>
    File('${Directory.systemTemp.path}/partition-$sha256');

/// Amène un fichier du serveur dans [part], en reprenant là où il en était,
/// puis contrôle son empreinte. `done` : il est entier et juste. Ni `done` ni
/// `problem` : arrêté. Une coupure lève une [ApiException] ou une erreur de
/// réseau, et ce qui est arrivé reste.
Future<({bool done, String? problem})> fetchFile(
  ApiClient api, {
  required String url,
  required int size,
  required String sha256,
  required Arriving part,
  required Future<int> Function() room,
  required FetchJob job,
  required void Function(int received) onProgress,
  void Function()? onData,
}) async {
  ({bool done, String? problem}) failed(String problem) =>
      (done: false, problem: problem);
  const stopped = (done: false, problem: null);

  var from = part.length;
  if (from > size) {
    part.clear();
    from = 0;
  }
  if (from < size) {
    if (size - from > await room()) {
      return failed('Espace insuffisant $onThisDevice');
    }
    if (job.stopped) return stopped;
    final response = await api.open(url, {
      'Accept-Encoding': 'identity',
      // Pas de If-Range : l'empreinte annoncée est contrôlée juste après, et le
      // rangement en ligne en a une autre, il renverrait tout depuis le début.
      if (from > 0) 'Range': 'bytes=$from-',
    });
    final chunks = StreamIterator(response.stream.timeout(_silence));
    var reading = false;
    try {
      if (job.stopped) return stopped;
      if (response.statusCode == 404) {
        return failed('Ce fichier n’est plus disponible');
      }
      final whole = response.statusCode == 200;
      // Un Wi-Fi public peut répondre sa propre page : ce n'est pas notre
      // fichier, on réessaiera.
      if (!whole && response.statusCode != 206 ||
          !_announced(response.headers).contains(sha256) ||
          !whole &&
              !(response.headers['content-range'] ?? '').startsWith(
                'bytes $from-',
              )) {
        throw ApiException.offline;
      }
      if (whole) from = 0;
      await part.open(fresh: whole);
      // À intervalle fixe : l'écran reste juste même si le réseau se tait.
      final shown = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => onProgress(from),
      );
      try {
        reading = true;
        job._onStop = chunks.cancel;
        while (await chunks.moveNext()) {
          if (job.stopped) break;
          await part.write(chunks.current);
          from += chunks.current.length;
          onData?.call();
          if (from > size) break;
        }
      } finally {
        shown.cancel();
        await part.close();
        onProgress(from);
      }
    } finally {
      // Refermer la connexion, même quand la réponse n'a pas été lue.
      await (reading ? chunks.cancel() : response.stream.listen(null).cancel());
    }
    if (job.stopped) return stopped;
    if (from < size) throw ApiException.offline; // coupé avant la fin
  }
  if (await part.fingerprint() != sha256) {
    try {
      part.clear();
    } on FileSystemException {
      // Le prochain essai le remplacera.
    }
    return failed('Le téléchargement a échoué. Réessaie.');
  }
  return (done: true, problem: null);
}
