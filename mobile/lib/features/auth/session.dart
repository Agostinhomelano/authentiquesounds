import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';

String roleName(Object? code) => switch (code) {
  'ADMIN' => 'Administrateur',
  'SOUS_ADMIN' => 'Sous-administrateur',
  'DIRIGEANT' => 'Dirigeant',
  _ => 'Choriste',
};

class Member {
  Member(this.json);

  final Map<String, dynamic> json;

  String get id => json['id'] as String;
  String get firstName => json['prenom'] as String;
  String get fullName => [
    json['prenom'],
    json['nom'],
    json['postnom'],
  ].where((part) => part != null && part != '').join(' ');
  String get email => json['email'] as String;

  /// S, A, T ou B. X : ne sait pas encore. Vide : jamais demandée.
  String get voice => json['voice'] as String? ?? '';
  String get phone => json['phone'] as String? ?? '';
  String? get photo => json['photo'] as String?;
  String get roleCode => json['role'] as String;

  /// Ce qu'un dirigeant dirige : COMMUNITY, FLOCK ou DISTRICT.
  String get level => json['level'] as String? ?? '';
  String? get leads => json['leads'] as String?;
  String get roleAndPlace => [roleName(roleCode), ?leads].join(' · ');

  /// Le seul qui nomme ou retire un administrateur.
  bool get isMain => roleCode == 'ADMIN';
  bool get isAdministrator => isMain || roleCode == 'SOUS_ADMIN';
  bool get canPublish => isAdministrator || roleCode == 'DIRIGEANT';
  String? get ministry =>
      (json['ministry'] as Map<String, dynamic>?)?['label'] as String?;
  Map<String, dynamic>? get community =>
      json['community'] as Map<String, dynamic>?;
}

class Session {
  const Session({
    this.ready = false,
    this.member,
    this.introSeen = false,
    this.expired = false,
    this.notice,
  });

  /// Faux le temps de relire la session gardée sur le téléphone.
  final bool ready;
  final Member? member;
  final bool introSeen;

  /// Le compte reste ouvert sur ce téléphone, mais il faut se reconnecter pour
  /// retrouver le serveur.
  final bool expired;

  /// Pourquoi le compte vient de se fermer ici.
  final String? notice;
}

/// Les partitions sont réservées aux dirigeants et aux administrateurs. Django
/// refuse les fichiers aux autres ; ici, on ne les propose pas.
final seesScoresProvider = Provider(
  (ref) =>
      ref.watch(sessionProvider.select((s) => s.member?.canPublish ?? false)),
);

/// Un code vient d'être envoyé par e-mail.
class CodeSent {
  CodeSent(this.email, Map<String, dynamic> json, {this.reset = false})
    : challenge = json['challenge_id'] as String,
      retryAfter = json['retry_after'] as int? ?? 60;

  final String email;
  final String challenge;
  final int retryAfter;

  /// Vrai pour un mot de passe oublié, faux pour confirmer un nouveau compte.
  final bool reset;
}

class SessionController extends Notifier<Session> {
  static const _memberKey = 'member';
  static const _introKey = 'intro_seen';

  ApiClient get _api => ref.read(apiProvider);
  SecretStore get _store => ref.read(secretStoreProvider);

  @override
  Session build() {
    final api = ref.watch(apiProvider)..onSessionLost = _lose;
    ref.onDispose(() => api.onSessionLost = null);
    unawaited(_restore());
    return const Session();
  }

  Future<void> _restore() async {
    final intro = await _store.read(_introKey) != null;
    // Le profil gardé permet d'entrer même sans réseau. Seule la déconnexion
    // l'efface.
    final saved = await _store.read(_memberKey);
    final open = await _api.hasSession;
    if (!ref.mounted) return;
    state = Session(
      ready: true,
      member: saved == null || _closed
          ? null
          : Member(jsonDecode(saved) as Map<String, dynamic>),
      introSeen: intro,
      notice: _notice,
      expired: saved != null && !_closed && !open,
    );
    if (open) {
      try {
        await refreshMember();
      } on ApiException {
        // Hors ligne : on garde le profil connu.
      }
    }
  }

  Future<void> refreshMember() async =>
      _keep(await _api.get('me/') as Map<String, dynamic>);

  Future<void> _keep(Map<String, dynamic> json) async {
    if (!ref.mounted) return;
    await _store.write(_memberKey, jsonEncode(json));
    if (!ref.mounted) return;
    state = Session(ready: true, member: Member(json), introSeen: true);
  }

  String? _notice;

  /// Fermée exprès, peut-être pendant que `_restore` relisait le profil.
  bool _closed = false;

  void _lose(String reason, {required bool closed}) {
    if (closed) {
      _closed = true;
      unawaited(_store.delete(_memberKey));
    }
    if (!ref.mounted) return;
    final member = closed ? null : state.member;
    _notice = closed ? reason : null;
    state = Session(
      notice: _notice,
      ready: state.ready,
      member: member,
      introSeen: state.introSeen,
      expired: member != null,
    );
  }

  Future<void> visit() async {
    await _store.write(_introKey, '1');
    state = Session(
      ready: true,
      member: state.member,
      introSeen: true,
      expired: state.expired,
    );
  }

  Future<void> _open(dynamic tokens) async {
    await _api.saveTokens(tokens as Map<String, dynamic>);
    _closed = false;
    await _store.write(_introKey, '1');
    await refreshMember();
  }

  /// Rend un code à saisir si l'e-mail n'est pas encore confirmé, sinon rien.
  Future<CodeSent?> login(String email, String password) async {
    try {
      await _open(
        await _api.post('auth/login/', {
          'email': email,
          'password': password,
          'device': thisDevice,
        }, public: true),
      );
      return null;
    } on ApiException catch (error) {
      if (error.code == 'email_not_verified') {
        return CodeSent(email, error.data);
      }
      rethrow;
    }
  }

  Future<CodeSent> register(Map<String, dynamic> form) async => CodeSent(
    form['email'] as String,
    await _api.post('auth/register/', form, public: true)
        as Map<String, dynamic>,
  );

  Future<CodeSent> askReset(String email) async => CodeSent(
    email,
    await _api.post('auth/password/reset/', {'email': email}, public: true)
        as Map<String, dynamic>,
    reset: true,
  );

  Future<CodeSent> resend(CodeSent sent) async => CodeSent(
    sent.email,
    await _api.post('auth/resend-code/', {
      'challenge_id': sent.challenge,
    }, public: true) as Map<String, dynamic>,
    reset: sent.reset,
  );

  Future<void> confirmEmail(CodeSent sent, String code) async => _open(
    await _api.post('auth/verify-email/', {
      'challenge_id': sent.challenge,
      'code': code,
      'device': thisDevice,
    }, public: true),
  );

  Future<void> confirmReset(CodeSent sent, String code, String password) =>
      _api.post('auth/password/reset/confirm/', {
        'challenge_id': sent.challenge,
        'code': code,
        'password': password,
      }, public: true);

  /// Seuls les champs changés sont envoyés.
  Future<void> updateMember(Map<String, dynamic> changes) async =>
      _keep(await _api.patch('me/', changes) as Map<String, dynamic>);

  /// Sans photo, retire celle du profil.
  Future<void> changePhoto(Uint8List? photo) async => _keep(
    (photo == null
            ? await _api.delete('me/photo/')
            : await _api.upload('me/photo/', photo, 'photo.jpg'))
        as Map<String, dynamic>,
  );

  /// Le serveur ferme les autres appareils et rend une session neuve à celui-ci.
  Future<void> changePassword(String current, String password) async => _open(
    await _api.post('me/password/', {
      'current_password': current,
      'password': password,
    }),
  );

  Future<void> logout() async {
    await _store.delete(_memberKey);
    state = const Session(ready: true, introSeen: true);
    await _api.logout();
  }
}

final sessionProvider = NotifierProvider<SessionController, Session>(
  SessionController.new,
);
