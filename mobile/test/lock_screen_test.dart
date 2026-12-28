import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:authentic_sounds/features/downloads/downloads.dart';
import 'package:authentic_sounds/features/library/models.dart';
import 'package:authentic_sounds/features/player/lock_screen.dart';
import 'package:authentic_sounds/features/player/player.dart';
import 'package:authentic_sounds/features/player/sound.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final work = WorkDetail.fromJson(
    song(
      resources: [
        resource('sop', 'AUDIO', voice: 'S'),
        resource('alto', 'AUDIO', voice: 'A'),
      ],
    ),
  );
  final version = work.versions.single;

  late FakeSound sound;
  late LockScreen screen;
  late PlayerController player;
  PlaybackState shown() => screen.playbackState.value;
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  var kept = <String, Uri>{};

  setUp(() async {
    kept = {};
    sound = FakeSound();
    screen = LockScreen();
    final box = ProviderContainer.test(
      overrides: [
        soundProvider.overrideWithValue(sound),
        keptAudioProvider.overrideWithValue((id) async => kept[id]),
        lockScreenProvider.overrideWithValue(screen),
      ],
    );
    box.listen(lockScreenLinkProvider, (_, _) {});
    player = box.read(playerProvider.notifier);
    await player.open(work, version, version.find('AUDIO', 'S')!);
    await settle();
  });

  test('montre le chant, la voix et la durée', () async {
    final item = screen.mediaItem.value!;
    expect(item.title, 'Grâce infinie');
    expect(item.artist, 'Soprano · Arrangement original');
    expect(item.duration, const Duration(seconds: 252));
    expect(shown().playing, isTrue);
    await player.chooseVoice('A');
    await settle();
    expect(screen.mediaItem.value!.artist, startsWith('Alto'));
  });

  test('les boutons commandent le lecteur', () async {
    await screen.pause();
    await settle();
    expect(sound.playing, isFalse);
    expect(shown().playing, isFalse);
    // Un casque peut envoyer deux fois le même ordre.
    await screen.pause();
    await settle();
    expect(sound.playing, isFalse);
    await screen.play();
    await settle();
    expect(shown().playing, isTrue);
    await screen.play();
    await settle();
    expect(shown().playing, isTrue);
  });

  test('un saut est aussitôt signalé, en lecture comme en pause', () async {
    await screen.fastForward();
    expect(shown().updatePosition, const Duration(seconds: 10));
    await screen.pause();
    await settle();
    await screen.seek(const Duration(seconds: 60));
    expect(shown().updatePosition, const Duration(seconds: 60));
    await screen.rewind();
    expect(shown().updatePosition, const Duration(seconds: 50));
  });

  test(
    'écran verrouillé : le réseau coupe, le fichier gardé continue',
    () async {
      sound.advanceTo(const Duration(seconds: 90));
      kept['sop'] = Uri.file('/garde/sop');
      sound
        ..brokenScheme = 'http'
        ..cut();
      await settle();
      await settle();
      expect(sound.loaded.last, ('/garde/sop', const Duration(seconds: 90)));
      expect(shown().playing, isTrue);
      expect(shown().processingState, AudioProcessingState.ready);
      expect(shown().updatePosition, const Duration(seconds: 90));
      await screen.pause();
      await settle();
      expect(shown().playing, isFalse);
      await screen.play();
      await screen.fastForward();
      await settle();
      expect(sound.position, const Duration(seconds: 100));
      expect(shown().playing, isTrue);
    },
  );

  test('arrêter, ou balayer l’application, retire la notification', () async {
    await screen.onTaskRemoved();
    await settle();
    expect(sound.playing, isFalse);
    expect(shown().processingState, AudioProcessingState.idle);
    expect(shown().playing, isFalse);
    // Sans chant, un bouton de casque ne fait rien.
    await screen.play();
    expect(sound.playing, isFalse);
  });

  testWidgets('la pochette devient une image pour Android', (tester) async {
    await tester.runAsync(() async {
      for (final old in Directory.systemTemp.listSync().whereType<File>()) {
        if (old.uri.pathSegments.last.startsWith('pochette-')) {
          old.deleteSync();
        }
      }
      await player.chooseVoice('A');
      for (var i = 0; i < 100; i++) {
        if (screen.mediaItem.value?.artUri != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final image = File.fromUri(screen.mediaItem.value!.artUri!);
      expect(image.readAsBytesSync().sublist(1, 4), 'PNG'.codeUnits);
      expect(image.lengthSync(), greaterThan(2000));
      image.copySync('build/pochette-test.png');
    });
  });
}
