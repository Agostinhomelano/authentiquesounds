import 'package:authentic_sounds/core/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

void main() {
  FakeServer rotating({Reply? refreshReply}) {
    var generation = 1;
    return FakeServer({
      'POST auth/refresh/': (request) {
        if (refreshReply != null) return refreshReply;
        // Comme Django : un jeton de renouvellement ne sert qu'une fois.
        if (!request.body.contains('"r$generation"')) {
          return (401, {'detail': 'Jeton déjà utilisé.'});
        }
        generation++;
        return (200, {'access': 'a$generation', 'refresh': 'r$generation'});
      },
      'GET me/': (request) =>
          request.headers['Authorization'] == 'Bearer a$generation'
          ? (200, member())
          : (401, {'detail': 'Jeton expiré.'}),
    });
  }

  test(
    'plusieurs appels ensemble ne renouvellent la session qu’une fois',
    () async {
      final server = rotating();
      final store = MemoryStore({'refresh_token': 'r1'});
      final api = ApiClient(server.client, store);
      await Future.wait([for (var i = 0; i < 4; i++) api.get('me/')]);
      expect(server.paths.where((p) => p.contains('refresh')), hasLength(1));
      expect(store.values['refresh_token'], 'r2');
    },
  );

  test(
    'un jeton d’accès expiré est remplacé puis l’appel est rejoué',
    () async {
      final server = rotating();
      final store = MemoryStore();
      final api = ApiClient(server.client, store);
      await api.saveTokens({'access': 'vieux', 'refresh': 'r1'});
      expect(await api.get('me/'), containsPair('prenom', 'Esther'));
      expect(server.paths, ['GET me/', 'POST auth/refresh/', 'GET me/']);
    },
  );

  test('le serveur se retrouve d’un réseau à l’autre', () async {
    const home = '10.0.0.1', church = '192.168.1.2';
    var here = home;
    final seen = <String>[];
    final client = MockClient((request) async {
      if (!request.url.path.endsWith('app/latest/')) seen.add(request.url.host);
      if (request.url.host != here) throw http.ClientException('injoignable');
      return http.Response('{}', 200);
    });
    final api = ApiClient(
      client,
      MemoryStore(),
      addresses: ['https://$home:8090', 'https://$church:8090'],
    );
    await api.getPublic('works/');
    await api.getPublic('works/');
    // L'appel qui échoue fait chercher l'autre adresse pour le suivant.
    here = church;
    await expectLater(api.getPublic('works/'), throwsA(ApiException.offline));
    await api.getPublic('works/');
    expect(seen, [home, home, home, church]);
    expect(await api.address(), 'https://$church:8090');
    here = '';
    api.forgetAddress();
    await expectLater(api.getPublic('works/'), throwsA(ApiException.offline));
    here = home;
    await api.getPublic('works/');
    expect(seen.last, home);
  });

  test('une session refusée est oubliée et signalée', () async {
    final server = rotating(refreshReply: (401, {'detail': 'Fermée.'}));
    final store = MemoryStore({'refresh_token': 'r1'});
    final lost = <bool>[];
    final api = ApiClient(server.client, store)
      ..onSessionLost = (_, {required closed}) => lost.add(closed);
    await expectLater(
      api.get('me/'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'signed_out')),
    );
    expect(lost, [false]);
    expect(store.values, isEmpty);
  });

  test('une session fermée exprès se distingue', () async {
    final server = rotating(
      refreshReply: (401, {'detail': 'Fermée.', 'code': 'session_closed'}),
    );
    final lost = <bool>[];
    final api = ApiClient(server.client, MemoryStore({'refresh_token': 'r1'}))
      ..onSessionLost = (_, {required closed}) => lost.add(closed);
    await expectLater(api.get('me/'), throwsA(isA<ApiException>()));
    expect(lost, [true]);
  });

  test('une coupure réseau ne ferme jamais la session', () async {
    final server = rotating()..offline = true;
    final store = MemoryStore({'refresh_token': 'r1'});
    final api = ApiClient(server.client, store);
    await expectLater(
      api.get('me/'),
      throwsA(isA<ApiException>().having((e) => e.isOffline, 'coupure', true)),
    );
    expect(store.values['refresh_token'], 'r1');
  });

  test('les erreurs de Django sont lues champ par champ', () {
    final fields = ApiException.from(400, '{"email":["Invalide."]}');
    expect(fields.fields, {'email': 'Invalide.'});
    final code = ApiException.from(400, '{"code":["Code faux ou expiré."]}');
    expect(code.fields, {'code': 'Code faux ou expiré.'});
    final conflict = ApiException.from(
      409,
      '{"code":"similar_found","detail":"Existe déjà."}',
    );
    expect(
      (conflict.code, conflict.message),
      ('similar_found', 'Existe déjà.'),
    );
    expect(
      ApiException.from(500, '<html>').message,
      contains('Une erreur est survenue'),
    );
    expect(ApiException.from(400, '["Trop tard."]').message, 'Trop tard.');
  });
}
