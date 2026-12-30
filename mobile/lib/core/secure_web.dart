import 'package:http/http.dart' as http;

/// Dans un navigateur, c'est lui qui contrôle le certificat.
http.Client secureClient(String authority) => http.Client();
