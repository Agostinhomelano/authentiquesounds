import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'device.dart';
import 'secure_native.dart' if (dart.library.js_interop) 'secure_web.dart';

/// Adresse du serveur. Se change au lancement avec --dart-define=API_URL=https://…
/// Plusieurs, séparées par des virgules, si le même serveur change de réseau.
/// Dans Chrome, elle reste vide : web_dev_config.yaml relaie /api vers Django.
const _configured = String.fromEnvironment('API_URL');
final serverAddresses = _configured.isNotEmpty || kIsWeb
    ? _configured.split(',')
    : const ['http://10.0.2.2:8000']; // l'ordinateur, vu de l'émulateur Android

/// Le nom du serveur dans la mémoire du téléphone, le même sur tout réseau.
String get apiUrl => serverAddresses.first;

/// Le certificat du serveur d'essai, donné à la fabrication (build_apk.py).
const _authority = String.fromEnvironment('SERVER_CA');

/// Un compte n'a qu'un téléphone à la fois, et un navigateur à côté.
const thisDevice = kIsWeb ? 'web' : 'phone';

class ApiException implements Exception {
  const ApiException(
    this.message, {
    this.status,
    this.code,
    this.fields = const {},
    this.data = const {},
  });

  /// Le serveur n'a pas répondu.
  static const offline = ApiException(
    'Pas de connexion. Vérifie ton Internet et réessaie.',
  );

  final String message;
  final int? status;
  final String? code;

  /// Erreurs par champ, pour les afficher au bon endroit.
  final Map<String, String> fields;
  final Map<String, dynamic> data;

  bool get isOffline => status == null;

  factory ApiException.from(int status, String text) {
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      json = null;
    }
    if (status == 429) {
      return ApiException(
        'Trop de tentatives. Réessaie dans quelques minutes.',
        status: status,
      );
    }
    if (json is! Map<String, dynamic>) {
      final first = json is List && json.isNotEmpty ? '${json.first}' : null;
      return ApiException(
        first ?? 'Une erreur est survenue. Réessaie dans un instant.',
        status: status,
      );
    }
    final fields = <String, String>{
      for (final MapEntry(:key, :value) in json.entries)
        if (key != 'detail' && key != 'code' && value is List)
          key: value.join(' '),
      if (json['code'] is List) 'code': (json['code'] as List).join(' '),
      // DRF rend parfois un texte seul au lieu d'une liste.
      if (json['code'] is String && json['detail'] == null)
        'code': json['code'] as String,
    };
    final detail = json['detail'];
    return ApiException(
      detail is String
          ? detail
          : fields['non_field_errors'] ??
                (fields.isEmpty
                    ? 'Une erreur est survenue. Réessaie dans un instant.'
                    : 'Certaines informations sont à corriger.'),
      status: status,
      code: detail != null && json['code'] is String
          ? json['code'] as String
          : null,
      fields: fields,
      data: json,
    );
  }

  @override
  String toString() => message;
}

typedef _Upload = ({
  Future<List<http.MultipartFile>> Function() files,
  Map<String, String> fields,
  int size,
  void Function(double part)? onSent,
  Map<String, String> headers,
});

/// Dit où en est l'envoi, de 0 à 1.
class _FormRequest extends http.MultipartRequest {
  _FormRequest(super.method, super.url, this.onSent);

  final void Function(double part)? onSent;

  @override
  http.ByteStream finalize() {
    final body = super.finalize();
    final (say, total) = (onSent, contentLength);
    if (say == null || total == 0) return body;
    var sent = 0;
    return http.ByteStream(
      body.map((bytes) {
        say((sent += bytes.length) / total);
        return bytes;
      }),
    );
  }
}

/// Petites valeurs privées, dans le stockage chiffré du téléphone.
class SecretStore {
  const SecretStore();

  static const _storage = FlutterSecureStorage();

  Future<String?> read(String key) => _storage.read(key: key);
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Parle à l'API et renouvelle la session quand le jeton d'accès expire.
class ApiClient {
  ApiClient(this._http, this._store, {List<String>? addresses})
    : _addresses = addresses ?? serverAddresses;

  static const _refreshKey = 'refresh_token';
  static const _timeout = Duration(seconds: 20);

  final http.Client _http;
  final SecretStore _store;
  final List<String> _addresses;

  /// L'adresse qui a répondu sur ce réseau.
  String? _found;
  Future<String>? _looking;
  String? _access;
  Future<bool>? _refreshing;

  /// Prévient la session que le serveur l'a refusée. `closed` : fermée exprès,
  /// par un nouveau mot de passe, un compte bloqué ou un autre téléphone. Sinon
  /// elle a expiré.
  void Function(String reason, {required bool closed})? onSessionLost;

  /// L'adresse du serveur ici. S'il y en a plusieurs, toutes sont essayées
  /// ensemble, et la première qui répond est gardée.
  Future<String> address() async =>
      _addresses.length == 1 ? _addresses.single : _found ?? await _look();

  /// Le réseau a changé, ou le serveur ne répond plus : il faudra le chercher.
  void forgetAddress() => _found = null;

  Future<String> _look() =>
      _looking ??= _tryAll().whenComplete(() => _looking = null);

  Future<String> _tryAll() async {
    final first = Completer<String?>();
    unawaited(
      Future.wait([
        for (final address in _addresses)
          () async {
            try {
              await _http
                  .get(Uri.parse('$address/api/v1/app/latest/'))
                  .timeout(const Duration(seconds: 8));
              if (!first.isCompleted) first.complete(address);
            } on Exception {
              // Pas sur ce réseau.
            }
          }(),
      ]).then((_) {
        if (!first.isCompleted) first.complete(null);
      }),
    );
    return _found = await first.future ?? (throw ApiException.offline);
  }

  Future<bool> get hasSession async => await _store.read(_refreshKey) != null;

  Future<void> saveTokens(Map<String, dynamic> tokens) async {
    // Le nouveau jeton est gardé avant tout usage : l'ancien ne marche plus.
    await _store.write(_refreshKey, tokens['refresh'] as String);
    _access = tokens['access'] as String;
  }

  Future<void> clearTokens() async {
    _access = null;
    await _store.delete(_refreshKey);
  }

  Future<void> logout() async {
    final refresh = await _store.read(_refreshKey);
    await clearTokens();
    if (refresh == null) return;
    try {
      await post('auth/logout/', {'refresh': refresh}, public: true);
    } on ApiException {
      // Hors ligne, la session est quand même fermée sur ce téléphone.
    }
  }

  Future<dynamic> get(String path, [Map<String, dynamic>? query]) =>
      _send('GET', path, query: query);

  /// Une adresse ouverte à tous, appelée sans la session.
  Future<dynamic> getPublic(String path) => _send('GET', path, public: true);

  /// `public` : adresse de connexion, à appeler sans jeton.
  Future<dynamic> post(
    String path,
    Map<String, dynamic> json, {
    bool public = false,
  }) => _send('POST', path, json: json, public: public);

  Future<dynamic> patch(String path, Map<String, dynamic> json) =>
      _send('PATCH', path, json: json);

  Future<dynamic> put(String path, [Map<String, dynamic>? json]) =>
      _send('PUT', path, json: json);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  /// Envoie un fichier, dans le champ « file ».
  Future<dynamic> upload(String path, List<int> bytes, String name) => _send(
    'PUT',
    path,
    file: (
      files: () async => [
        http.MultipartFile.fromBytes('file', bytes, filename: name),
      ],
      fields: const {},
      size: bytes.length,
      onSent: null,
      headers: const {},
    ),
  );

  /// Envoie des fichiers du téléphone, dans le champ « files », sans les
  /// charger en mémoire. `headers` accompagne chaque nouvel essai.
  Future<dynamic> uploadFiles(
    String path,
    List<PickedFile> files, {
    Map<String, String> fields = const {},
    void Function(double part)? onSent,
    String method = 'PUT',
    Map<String, String> headers = const {},
  }) => _send(
    method,
    path,
    file: (
      files: () async {
        try {
          return await Future.wait([
            for (final file in files)
              http.MultipartFile.fromPath(
                'files',
                file.path,
                filename: file.name,
              ),
          ]);
        } on FileSystemException {
          // Android a pu vider le dossier temporaire.
          throw const ApiException(
            'Ce fichier n’est plus disponible. Choisis-le à nouveau.',
            status: 400,
          );
        }
      },
      fields: fields,
      size: files.fold(0, (sum, file) => sum + file.size),
      onSent: onSent,
      headers: headers,
    ),
  );

  /// Ouvre un fichier du serveur sans le charger en mémoire. `url` vient d'une
  /// fiche. Le contenu arrive au fil de l'eau, ou s'interrompt par une
  /// [http.ClientException].
  Future<http.StreamedResponse> open(String url, Map<String, String> headers) =>
      _authorized(
        (token) => _start('GET', url, token, headers: headers),
        (response) => response.stream.listen(null).cancel(),
      );

  /// Envoie avec le jeton, et une seconde fois s'il avait expiré.
  Future<R> _authorized<R extends http.BaseResponse>(
    Future<R> Function(String? token) send, [
    Future<void> Function(R refused)? drop,
  ]) async {
    if (_access == null && await hasSession) await _refresh();
    final used = _access;
    final response = await send(used);
    if (response.statusCode != 401 || used == null) return response;
    await drop?.call(response);
    // Un autre appel a peut-être déjà renouvelé le jeton entre-temps.
    if (_access == used) await _refresh();
    return send(_access);
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? json,
    _Upload? file,
    bool public = false,
  }) async {
    Future<http.Response> send(String? token) =>
        _raw(method, path, query, json, token, file);
    final response = await (public ? send(null) : _authorized(send));
    final text = utf8.decode(response.bodyBytes);
    if (response.statusCode == 401 && !public && !await hasSession) {
      throw const ApiException(
        'Reconnecte-toi pour continuer.',
        status: 401,
        code: 'signed_out',
      );
    }
    if (response.statusCode >= 400) {
      throw ApiException.from(response.statusCode, text);
    }
    try {
      return text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      // Un Wi-Fi public peut répondre sa propre page à la place du serveur.
      throw ApiException.offline;
    }
  }

  Future<http.Response> _raw(
    String method,
    String path,
    Map<String, dynamic>? query,
    Map<String, dynamic>? json,
    String? token, [
    _Upload? file,
  ]) async {
    var place = '/api/v1/$path';
    if (query != null && query.isNotEmpty) {
      place = '${Uri.parse(place).replace(queryParameters: query)}';
    }
    final response = await _start(method, place, token, json: json, file: file);
    try {
      return await http.Response.fromStream(response).timeout(_timeout);
    } on http.ClientException {
      throw _lost();
    } on TimeoutException {
      throw _lost();
    }
  }

  ApiException _lost() {
    forgetAddress();
    return ApiException.offline;
  }

  /// `place` : le chemin, sans l'adresse du serveur.
  Future<http.StreamedResponse> _start(
    String method,
    String place,
    String? token, {
    Map<String, dynamic>? json,
    _Upload? file,
    Map<String, String> headers = const {},
  }) async {
    final uri = Uri.parse('${await address()}$place');
    final http.BaseRequest request;
    if (file != null) {
      request = _FormRequest(method, uri, file.onSent)
        ..headers.addAll(file.headers)
        ..fields.addAll(file.fields)
        ..files.addAll(await file.files());
    } else {
      request = http.Request(method, uri);
      if (json != null) {
        request.headers['Content-Type'] = 'application/json';
        (request as http.Request).body = jsonEncode(json);
      }
    }
    request.headers.addAll(headers);
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    // Un gros fichier part lentement sur un réseau faible : 15 Ko par seconde.
    final wait = _timeout + Duration(seconds: (file?.size ?? 0) ~/ 15000);
    try {
      return await _http.send(request).timeout(wait);
    } on http.ClientException {
      throw _lost();
    } on TimeoutException {
      throw _lost();
    }
  }

  /// Un seul renouvellement à la fois : chaque jeton ne sert qu'une fois.
  Future<bool> _refresh() =>
      _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<bool> _doRefresh() async {
    final refresh = await _store.read(_refreshKey);
    if (refresh == null) return false;
    final response = await _raw('POST', 'auth/refresh/', null, {
      'refresh': refresh,
      'device': thisDevice,
    }, null);
    if (response.statusCode == 200) {
      await saveTokens(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      );
      return true;
    }
    if (response.statusCode == 401) {
      await clearTokens();
      final refused = ApiException.from(401, utf8.decode(response.bodyBytes));
      onSessionLost?.call(
        refused.message,
        closed: refused.code == 'session_closed',
      );
      return false;
    }
    throw ApiException.from(
      response.statusCode,
      utf8.decode(response.bodyBytes),
    );
  }
}

final secretStoreProvider = Provider((ref) => const SecretStore());
final httpClientProvider = Provider<http.Client>((ref) {
  final client = secureClient(_authority);
  ref.onDispose(client.close);
  return client;
});
final apiProvider = Provider((ref) {
  final api = ApiClient(
    ref.watch(httpClientProvider),
    ref.watch(secretStoreProvider),
  );
  if (serverAddresses.length > 1) {
    ref.listen(networkProvider, (_, _) => api.forgetAddress());
  }
  return api;
});
