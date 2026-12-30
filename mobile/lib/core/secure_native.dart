import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// `authority` : le certificat, en base64, de la seule autorité acceptée. Vide :
/// celles que le téléphone connaît déjà.
http.Client secureClient(String authority) {
  if (authority.isEmpty) return http.Client();
  final context = SecurityContext(withTrustedRoots: false)
    ..setTrustedCertificatesBytes(base64Decode(authority));
  return IOClient(HttpClient(context: context));
}
