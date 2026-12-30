import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../library/covers.dart';
import '../library/models.dart';
import 'player.dart';
import 'sound.dart';

/// Notification et écran verrouillé. Ne décide de rien : les boutons passent
/// au lecteur, et l'affichage recopie ce qu'il joue.
class LockScreen extends BaseAudioHandler {
  PlayerController? _player;
  Playback? _now;
  String? _shown;

  Future<Uri?> Function(Work work)? _pictureOf;

  void connect(
    PlayerController player,
    Future<Uri?> Function(Work work) pictureOf,
  ) {
    _player = player;
    _pictureOf = pictureOf;
  }

  void show(Playback? now, Duration position) {
    // Au repos, un bouton de casque ne doit rien lancer.
    _now = now?.resting ?? true ? null : now;
    if (now == null || now.resting) {
      _shown = null;
      // « idle » retire la notification et arrête le service Android.
      playbackState.add(PlaybackState());
      return;
    }
    final item = MediaItem(
      id: now.audio.id,
      title: now.work.title,
      artist: now.subtitle,
      album: 'Authentic Sounds',
      duration: now.duration,
    );
    final key = '${item.id} ${item.duration}';
    if (key != _shown) {
      _shown = key;
      unawaited(_showItem(item, now.work, key));
    }
    playbackState.add(
      PlaybackState(
        // Repliée, la notification montre les trois du milieu.
        controls: [
          _back,
          _previous,
          now.playing ? _pause : _play,
          _next,
          _ahead,
        ],
        androidCompactActionIndices: const [1, 2, 3],
        systemActions: const {MediaAction.seek},
        processingState: now.loading
            ? AudioProcessingState.loading
            : now.failed
            ? AudioProcessingState.error
            : now.finished
            ? AudioProcessingState.completed
            : AudioProcessingState.ready,
        playing: now.playing,
        updatePosition: position,
      ),
    );
  }

  Future<void> _showItem(MediaItem item, Work work, String key) async {
    mediaItem.add(item);
    Uri? cover;
    try {
      cover = await _pictureOf?.call(work);
    } on Exception {
      // Hors ligne, et image jamais vue : le dessin la remplace.
    }
    cover ??= await _drawing(work.id);
    // La voix a pu changer pendant le dessin de la pochette.
    if (cover != null && key == _shown) {
      mediaItem.add(item.copyWith(artUri: cover));
    }
  }

  static const _back = MediaControl(
    androidIcon: 'drawable/audio_service_fast_rewind',
    label: 'Reculer de 10 secondes',
    action: MediaAction.rewind,
  );
  static const _previous = MediaControl(
    androidIcon: 'drawable/audio_service_skip_previous',
    label: 'Chant précédent',
    action: MediaAction.skipToPrevious,
  );
  static const _next = MediaControl(
    androidIcon: 'drawable/audio_service_skip_next',
    label: 'Chant suivant',
    action: MediaAction.skipToNext,
  );
  static const _ahead = MediaControl(
    androidIcon: 'drawable/audio_service_fast_forward',
    label: 'Avancer de 10 secondes',
    action: MediaAction.fastForward,
  );
  static const _play = MediaControl(
    androidIcon: 'drawable/audio_service_play_arrow',
    label: 'Lecture',
    action: MediaAction.play,
  );
  static const _pause = MediaControl(
    androidIcon: 'drawable/audio_service_pause',
    label: 'Pause',
    action: MediaAction.pause,
  );
  @override
  Future<void> play() async {
    if (_now?.playing == false) await _player?.toggle();
  }

  @override
  Future<void> pause() async {
    if (_now?.playing == true) await _player?.toggle();
  }

  @override
  Future<void> skipToNext() async => _player?.next();
  @override
  Future<void> skipToPrevious() async => _player?.previous();
  @override
  Future<void> stop() async => _player?.rest();
  @override
  Future<void> seek(Duration position) async => _player?.seek(position);
  @override
  Future<void> rewind() async => _player?.back();
  @override
  Future<void> fastForward() async => _player?.forward();

  /// L'application est balayée hors des applications récentes.
  @override
  Future<void> onTaskRemoved() => stop();
}

/// Android demande une image : la pochette dessinée est convertie une fois.
Future<Uri?> _drawing(String workId) async {
  if (kIsWeb) return null;
  try {
    final asset = Cover.assetOf(workId);
    final name = asset.split('/').last.replaceAll('.svg', '.png');
    final file = File('${Directory.systemTemp.path}/pochette-$name');
    if (!await file.exists()) {
      final drawing = await vg.loadPicture(SvgAssetLoader(asset), null);
      const side = 512.0;
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder)
        ..scale(side / drawing.size.width, side / drawing.size.height)
        ..drawPicture(drawing.picture);
      final image = await recorder.endRecording().toImage(
        side.toInt(),
        side.toInt(),
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      drawing.picture.dispose();
      image.dispose();
      // Renommé à la fin : une écriture coupée ne laisse pas d'image abîmée.
      final draft = File('${file.path}.tmp');
      await draft.writeAsBytes(bytes!.buffer.asUint8List());
      await draft.rename(file.path);
    }
    return file.uri;
  } on Object {
    return null; // La lecture compte plus que son image.
  }
}

/// À appeler avant l'application. Sans écran verrouillé, elle marche quand même.
Future<LockScreen?> startLockScreen() async {
  try {
    return await AudioService.init(
      builder: LockScreen.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'cd.enaa.authentic_sounds.lecture',
        androidNotificationChannelName: 'Lecture des chants',
        androidNotificationIcon: 'drawable/ic_notification',
        notificationColor: AppColors.brown,
        // Sinon Android 12 et plus peut refuser de reprendre après une pause.
        androidStopForegroundOnPause: false,
      ),
    );
  } on Object catch (error) {
    debugPrint('Écran verrouillé indisponible : $error');
    return null;
  }
}

final lockScreenProvider = Provider<LockScreen?>((ref) => null);

/// Relie le lecteur à l'écran verrouillé tant que l'application est ouverte.
final lockScreenLinkProvider = Provider<void>((ref) {
  final screen = ref.watch(lockScreenProvider);
  if (screen == null) return;
  screen.connect(
    ref.watch(playerProvider.notifier),
    (work) => ref.read(coverStoreProvider).fileOf(work),
  );
  ref.listen(
    playerProvider,
    (_, now) => screen.show(now, ref.read(soundProvider).position),
  );
});
