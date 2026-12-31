import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

typedef SoundState = ({bool playing, bool loading, bool finished});

/// Le son du téléphone. Seul fichier qui connaît le module audio :
/// les tests le remplacent par un faux.
class Sound {
  late final _player = AudioPlayer();

  Stream<SoundState> get states => _player.playerStateStream.map(
    (state) => (
      playing: state.playing,
      loading:
          state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering,
      finished: state.processingState == ProcessingState.completed,
    ),
  );

  /// Coupure du réseau ou fichier illisible pendant l'écoute.
  Stream<void> get errors => _player.errorStream;
  Stream<Duration?> get durations => _player.durationStream;
  Stream<Duration> get positions => _player.positionStream;
  Duration get position => _player.position;

  Future<void> load(Uri address, Duration start) async {
    // Dans un navigateur, le module (just_audio_web 0.4.16) rejoue toujours le
    // premier chant ouvert. L'arrêter lui fait oublier ce chant.
    if (kIsWeb) await _player.stop();
    await _player.setUrl('$address', initialPosition: start);
  }

  /// Se termine à la fin du chant : ne pas l'attendre.
  Future<void> play() => _player.play();
  Future<void> pause() => _player.pause();
  Future<void> stop() => _player.stop();
  Future<void> seek(Duration position) => _player.seek(position);
  Future<void> dispose() => _player.dispose();
}

/// Un lecteur à part, pour un fichier qu'on prépare. Qui le prend le ferme.
final newSoundProvider = Provider<Sound Function()>((_) => Sound.new);

final soundProvider = Provider((ref) {
  final sound = Sound();
  ref.onDispose(sound.dispose);
  return sound;
});
