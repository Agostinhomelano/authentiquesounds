import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/database.dart';
import '../auth/session.dart';
import 'player.dart';
import 'sound.dart';

/// Les écoutes de chaque chant, de la plus ancienne à la plus récente.
typedef Listens = Map<String, List<DateTime>>;

/// Ce que la personne écoute. Reste sur cet appareil : rien n'est envoyé, et
/// chaque compte a le sien.
class ListensController extends AsyncNotifier<Listens> {
  /// Au-delà, une écoute ne dit plus rien des goûts d'aujourd'hui.
  static const _kept = Duration(days: 180);
  static const _most = 100;

  AppDatabase get _db => ref.read(databaseProvider);
  String get _name => 'listens:${ref.read(sessionProvider).member?.id ?? ''}';

  @override
  Future<Listens> build() async {
    ref.watch(sessionProvider.select((s) => s.member?.id));
    final kept = await _db.readSheet(_name);
    if (kept == null) return const {};
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(kept) as Map<String, dynamic>).entries)
          key: [
            for (final time in value as List)
              DateTime.fromMillisecondsSinceEpoch(time as int),
          ],
      };
    } on Object {
      return const {}; // Illisible : on recompte, l'écoute continue.
    }
  }

  Future<void> add(String work, DateTime time) async {
    final name = _name;
    final before = await future;
    // Le compte a changé entre-temps : cette écoute n'est pas à lui.
    if (!ref.mounted || name != _name) return;
    final oldest = time.subtract(_kept);
    final next = <String, List<DateTime>>{};
    for (final id in {...before.keys, work}) {
      final times = [
        for (final heard in before[id] ?? const <DateTime>[])
          if (heard.isAfter(oldest)) heard,
        if (id == work) time,
      ];
      if (times.isEmpty) continue;
      next[id] = times.length > _most
          ? times.sublist(times.length - _most)
          : times;
    }
    state = AsyncData(next);
    try {
      await _db.keepSheet(
        name,
        jsonEncode({
          for (final MapEntry(:key, :value) in next.entries)
            key: [for (final time in value) time.millisecondsSinceEpoch],
        }),
      );
    } on Object {
      // Téléphone plein : l'écoute compte plus que son souvenir.
    }
  }
}

final listensProvider = AsyncNotifierProvider<ListensController, Listens>(
  ListensController.new,
);

/// Compte une écoute après 30 secondes entendues, ou la moitié d'un chant
/// court. Le temps sauté en avançant ne compte pas.
class ListenCounter {
  ListenCounter(this._count);

  static const _enough = Duration(seconds: 30);

  /// Un plus grand écart est un saut, pas de l'écoute.
  static const _jump = Duration(seconds: 5);

  final void Function(String work) _count;

  Playback? _now;
  Duration _last = Duration.zero;
  Duration _heard = Duration.zero;
  bool _counted = false;

  void follow(Playback? now) {
    final before = _now;
    _now = now;
    if (now == null) return;
    // Changer de voix continue la même écoute ; réécouter en commence une.
    final again = before?.finished == true && !now.finished;
    if (before?.work.id != now.work.id || again) {
      _last = Duration.zero;
      _heard = Duration.zero;
      _counted = false;
    }
  }

  void advance(Duration position) {
    final step = position - _last;
    _last = position;
    final now = _now;
    if (now == null || !now.playing || now.loading || _counted) return;
    if (step <= Duration.zero || step > _jump) return;
    _heard += step;
    final half = now.duration ~/ 2;
    final needed = half > Duration.zero && half < _enough ? half : _enough;
    if (_heard < needed) return;
    _counted = true;
    _count(now.work.id);
  }
}

/// Branche le compteur sur le lecteur tant que l'application est ouverte.
final listensLinkProvider = Provider<void>((ref) {
  final counter = ListenCounter(
    (work) =>
        unawaited(ref.read(listensProvider.notifier).add(work, DateTime.now())),
  );
  ref.listen(
    playerProvider,
    (_, now) => counter.follow(now),
    fireImmediately: true,
  );
  final positions = ref.watch(soundProvider).positions.listen(counter.advance);
  ref.onDispose(positions.cancel);
});
