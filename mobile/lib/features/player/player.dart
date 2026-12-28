import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../downloads/downloads.dart';
import '../library/models.dart';
import 'sound.dart';

/// Ce qui est dans le lecteur : un chant, une version et une voix.
class Playback {
  const Playback(
    this.work,
    this.version,
    this.audio, {
    this.playing = false,
    this.loading = true,
    this.finished = false,
    this.failed = false,
    this.realDuration,
  });

  final WorkDetail work;
  final Version version;
  final Resource audio;
  final bool playing;
  final bool loading;
  final bool finished;
  final bool failed;
  final Duration? realDuration;

  /// Durée lue dans le fichier, ou celle du serveur en attendant.
  Duration get duration =>
      realDuration ?? Duration(milliseconds: audio.durationMs);

  String get subtitle => '${audio.part.name} · ${version.label}';

  Playback copy({
    bool? playing,
    bool? loading,
    bool? finished,
    bool? failed,
    Duration? realDuration,
  }) => Playback(
    work,
    version,
    audio,
    playing: playing ?? this.playing,
    loading: loading ?? this.loading,
    finished: finished ?? this.finished,
    failed: failed ?? this.failed,
    realDuration: realDuration ?? this.realDuration,
  );
}

class PlayerController extends Notifier<Playback?> {
  static const step = Duration(seconds: 10);

  late Sound _sound;

  /// Change à chaque chargement : un ancien chargement en retard est ignoré.
  int _load = 0;
  bool _ready = false;

  /// Vrai si le son vient d'un fichier gardé sur le téléphone.
  bool _kept = false;

  /// Déjà passé d'une source à l'autre : une seule fois, pour ne pas tourner
  /// en rond si les deux échouent.
  bool _switched = false;

  /// Où reprendre après une coupure.
  Duration _resume = Duration.zero;

  @override
  Playback? build() {
    _sound = ref.watch(soundProvider);
    final listeners = [
      _sound.states.listen(_onState),
      // Pendant un chargement, c'est lui qui annonce son échec.
      _sound.errors.listen((_) {
        if (_ready) unawaited(_switchSource());
      }),
      _sound.durations.listen((duration) {
        if (_ready && duration != null) {
          state = state?.copy(realDuration: duration);
        }
      }),
    ];
    ref.onDispose(() {
      for (final listener in listeners) {
        listener.cancel();
      }
    });
    return null;
  }

  void _onState(SoundState sound) {
    final now = state;
    // Pendant un chargement, le module parle encore de l'ancien audio.
    if (now == null || now.failed || !_ready) return;
    if (sound.finished && sound.playing && !now.finished) {
      // À la fin, le module se croit encore en lecture. Une seule fois : en
      // réécoutant, il annonce encore « terminé » pendant un instant.
      unawaited(_sound.pause());
    }
    state = now.copy(
      playing: sound.playing && !sound.finished,
      loading: sound.loading,
      finished: sound.finished,
    );
  }

  void _fail() {
    if (_ready) _resume = _sound.position;
    _ready = false;
    state = state?.copy(playing: false, loading: false, failed: true);
  }

  /// La lecture s'est coupée. Le réseau manque peut-être, mais le fichier est
  /// arrivé entre-temps ; ou bien le fichier gardé a disparu.
  Future<void> _switchSource() async {
    final now = state;
    final wasKept = _kept;
    _fail();
    if (now == null || _switched) return;
    final load = _load;
    if (!wasKept && await ref.read(keptAudioProvider)(now.audio.id) == null) {
      return;
    }
    if (load != _load || !ref.mounted) return;
    await _start(
      Playback(now.work, now.version, now.audio),
      _resume,
      play: now.playing,
      online: wasKept,
      switched: true,
    );
  }

  /// Écoute une voix. Si elle est déjà dans le lecteur, elle continue.
  Future<void> open(WorkDetail work, Version version, Resource audio) async {
    final now = state;
    if (now != null && now.audio.id == audio.id && !now.failed) {
      if (!now.playing && !now.loading) await toggle();
      return;
    }
    await _start(Playback(work, version, audio), Duration.zero, play: true);
  }

  Future<void> chooseVoice(String voice) async {
    final now = state;
    final audio = now?.version.find('AUDIO', voice);
    if (now == null || audio == null || audio.id == now.audio.id) return;
    // Deux enregistrements séparés n'ont pas le même départ : on ne garde la
    // position que si le serveur les dit synchronisés.
    final together =
        audio.syncGroup != null && audio.syncGroup == now.audio.syncGroup;
    await _start(
      Playback(now.work, now.version, audio),
      together && !now.finished ? _sound.position : Duration.zero,
      play: now.playing || now.loading || now.finished || now.failed,
    );
  }

  Future<void> _start(
    Playback next,
    Duration position, {
    required bool play,
    bool online = false,
    bool switched = false,
  }) async {
    final load = ++_load;
    _ready = false;
    _resume = position;
    _switched = switched;
    state = next;
    try {
      await _sound.pause();
      if (load != _load) return;
      _kept = !online && await _loadKept(next.audio, position, load);
      if (load != _load) return;
      if (!_kept) {
        await _sound.load(
          Uri.base.resolve('$apiUrl${next.audio.url}'),
          position,
        );
        if (load != _load) return;
      }
      _ready = true;
      state = state?.copy(loading: false);
      if (play) unawaited(_play());
    } on Exception {
      if (load == _load) _fail();
    }
  }

  /// Le fichier du téléphone d'abord : ni attente, ni forfait.
  Future<bool> _loadKept(Resource audio, Duration position, int load) async {
    final file = await ref.read(keptAudioProvider)(audio.id);
    if (file == null || load != _load) return false;
    try {
      await _sound.load(file, position);
      return true;
    } on Exception {
      return false;
    }
  }

  Future<void> _play() async {
    final load = _load;
    try {
      await _sound.play();
    } on Exception {
      if (load == _load) _fail();
    }
  }

  Future<void> toggle() async {
    final now = state;
    if (now == null) return;
    if (now.failed) return retry();
    if (!_ready) return;
    if (now.playing) return _sound.pause();
    if (now.finished) await _sound.seek(Duration.zero);
    unawaited(_play());
  }

  /// Reprend là où l'écoute s'est coupée.
  Future<void> retry() async {
    final now = state;
    if (now == null) return;
    await _start(
      Playback(now.work, now.version, now.audio),
      _resume,
      play: true,
    );
  }

  Future<void> seek(Duration position) async {
    final now = state;
    if (now == null || !_ready) return;
    final end = now.duration;
    await _sound.seek(
      position < Duration.zero
          ? Duration.zero
          : position > end
          ? end
          : position,
    );
    // L'écran verrouillé compte le temps seul : on lui signale le saut.
    state = state?.copy();
  }

  Future<void> forward() => seek(_sound.position + step);
  Future<void> back() => seek(_sound.position - step);

  /// Compte fermé : ses fichiers ne servent plus avant la reconnexion.
  Future<void> closeKept() async {
    if (_kept && state != null) await close();
  }

  Future<void> close() async {
    _load++;
    _ready = false;
    state = null;
    await _sound.stop();
  }
}

final playerProvider = NotifierProvider<PlayerController, Playback?>(
  PlayerController.new,
);

/// Position à part : elle change sans cesse, seule la barre se redessine.
final positionProvider = StreamProvider.autoDispose<Duration>((ref) async* {
  final sound = ref.watch(soundProvider);
  yield sound.position;
  yield* sound.positions;
});

String clock(Duration time) {
  final seconds = time.inSeconds;
  return '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
}
