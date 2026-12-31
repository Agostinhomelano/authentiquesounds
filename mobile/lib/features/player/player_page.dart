import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../../frame.dart';
import '../auth/session.dart';
import '../downloads/download_widgets.dart';
import '../library/covers.dart';
import '../library/models.dart';
import '../library/my_lyrics.dart';
import '../lists/heart.dart';
import 'player.dart';

class PlayerPage extends ConsumerWidget {
  const PlayerPage({super.key});

  /// En quittant le lecteur, on arrive sur la page du chant qu'on entend.
  void _leave(BuildContext context, WidgetRef ref) {
    final router = GoRouter.of(context);
    // Le menu d'un grand écran mène ailleurs : on y va directement.
    if (ref.read(leavingByMenuProvider).value) return;
    final player = ref.read(playerProvider.notifier);
    final id = ref.read(playerProvider)?.work.id;
    if (id == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final under = RegExp(r'^/song/([^/]+)$')
          .firstMatch(openedPages(router).last)?[1];
      // La lecture est partie de cette page, puis a changé de chant.
      if (under != null && under != id && player.heard(under)) {
        router.replace('/song/$id');
      } else {
        openPageOf(router, '/song/$id');
      }
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playerProvider);
    final player = ref.read(playerProvider.notifier);
    return PopScope(
      onPopInvokedWithResult: (left, _) {
        if (left) _leave(context, ref);
      },
      child: AppPage(
        broad: true,
        wood: 420,
        children: [
          Row(
            children: [
              RoundButton(
                'down',
                'Réduire le lecteur',
                () => goBack(
                  context,
                  now == null ? '/home' : '/song/${now.work.id}',
                ),
              ),
              const SizedBox(width: 44),
              Expanded(
                child: Text(
                  'Lecture',
                  textAlign: TextAlign.center,
                  style: body(14.5, 700),
                ),
              ),
              if (now == null)
                const SizedBox(width: 88)
              else ...[
                RoundButton(
                  'queue',
                  'File d’attente',
                  () => openPage(context, '/queue'),
                ),
                HeartButton(now.work.id),
              ],
            ],
          ),
          const SizedBox(height: 18),
          if (now == null)
            const InfoPanel('Aucun chant en cours de lecture.')
          else
            ..._content(context, now, player),
        ],
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    Playback now,
    PlayerController player,
  ) {
    final roomy = WideScreen.roomy(context);
    final screen = MediaQuery.sizeOf(context);
    final cover = roomy
        ? min(440.0, min(screen.width * .4, screen.height - 180))
        : min(272.0, screen.height * .32);
    void openSong() => goBack(context, '/song/${now.work.id}');
    final picture = GestureDetector(
      excludeFromSemantics: true,
      onTap: openSong,
      child: SongCover(now.work, size: cover, radius: 24),
    );
    final controls = [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: openSong,
                  child: Semantics(
                    header: true,
                    child: Text(now.work.title, style: title(25)),
                  ),
                ),
                Text(now.subtitle, style: body(14, 500, AppColors.textSoft)),
              ],
            ),
          ),
          DownloadMark(now.work, now.version, now.audio),
        ],
      ),
      const SizedBox(height: 18),
      if (now.version.audios.length > 1) ...[
        _Voices(now, player.chooseVoice),
        const SizedBox(height: 14),
      ],
      if (now.failed) ...[
        ErrorPanel(
          'Lecture impossible. Vérifie ta connexion et réessaie.',
          onRetry: player.retry,
        ),
        const SizedBox(height: 8),
      ],
      SongProgress(now, player.seek),
      const SizedBox(height: 10),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          SkipButton('prev', 'Chant précédent', player.previous),
          _Jump('back10', 'Reculer de 10 secondes', player.back),
          PlayButton(now, player.toggle, size: 74),
          _Jump('ahead10', 'Avancer de 10 secondes', player.forward),
          SkipButton(
            'next',
            'Chant suivant',
            player.hasNext ? player.next : null,
          ),
        ],
      ),
      const SizedBox(height: 14),
      OrderChoice(player),
      const SizedBox(height: 14),
      _LyricsButton(now.work, now.version),
    ];
    if (!roomy) {
      return [Center(child: picture), const SizedBox(height: 20), ...controls];
    }
    return [
      const SizedBox(height: 12),
      Row(
        spacing: 48,
        children: [
          picture,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: controls,
            ),
          ),
        ],
      ),
    ];
  }
}

/// Dans l'ordre, le même chant en boucle, ou au hasard.
class OrderChoice extends StatelessWidget {
  const OrderChoice(this.player, {super.key});

  final PlayerController player;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 6,
    children: [
      for (final (order, icon, label, name) in const [
        (PlayOrder.normal, 'repeat', 'Dans l’ordre', 'Lire dans l’ordre'),
        (PlayOrder.repeat, 'repeat1', 'Répéter', 'Répéter ce chant'),
        (PlayOrder.shuffle, 'shuffle', 'Aléatoire', 'Lecture aléatoire'),
      ])
        Expanded(child: _button(order, icon, label, name)),
    ],
  );

  Widget _button(PlayOrder order, String icon, String label, String name) {
    final on = order == player.order;
    final color = on ? AppColors.amber : AppColors.textSoft;
    void choose() => player.setOrder(order);
    return Semantics(
      button: true,
      selected: on,
      label: name,
      excludeSemantics: true,
      onTap: choose,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: choose,
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                spacing: 6,
                children: [
                  AppIcon(icon, color: color, size: 20),
                  Text(label, style: body(13, on ? 700 : 500, color)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Ouvre les paroles, ou propose d'en ajouter quand il n'y en a pas.
class _LyricsButton extends ConsumerWidget {
  const _LyricsButton(this.work, this.version);

  final WorkDetail work;
  final Version version;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine =
        ref.watch(sessionProvider).member != null &&
        ref.watch(myLyricsProvider).value?.of(version.id) != null;
    final words = work.wordsOf(version, mine: mine);
    final exists = mine || words.lyrics != null;
    return AppButton(
      exists ? 'Paroles' : 'Ajouter des paroles',
      icon: 'text',
      secondary: true,
      onPressed: () => exists
          ? openPage(context, '/sing')
          : addLyrics(context, ref, work, version),
    );
  }
}

class PlayButton extends StatelessWidget {
  const PlayButton(this.now, this.onPressed, {super.key, this.size = 44});

  final Playback now;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) => now.loading
      ? Semantics(
          label: 'Chargement du chant',
          child: Container(
            width: size,
            height: size,
            padding: EdgeInsets.all(size * .28),
            decoration: const BoxDecoration(
              color: AppColors.amber,
              shape: BoxShape.circle,
            ),
            child: const CircularProgressIndicator(
              strokeWidth: 2.5,
              color: AppColors.ebony,
            ),
          ),
        )
      : RoundButton(
          now.playing ? 'pause' : 'play',
          now.playing ? 'Pause' : 'Lecture',
          onPressed,
          background: AppColors.amber,
          color: AppColors.ebony,
          size: size,
          iconSize: size * .43,
        );
}

/// Passe d'un chant à l'autre. Pâle quand il n'y en a pas.
class SkipButton extends StatelessWidget {
  const SkipButton(this.icon, this.label, this.onPressed, {super.key});

  final String icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => RoundButton(
    icon,
    label,
    onPressed,
    color: onPressed == null
        ? AppColors.textSoft.withAlpha(90)
        : AppColors.text,
    iconSize: 26,
  );
}

class _Jump extends StatelessWidget {
  const _Jump(this.icon, this.label, this.onPressed);

  final String icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      RoundButton(icon, label, onPressed, size: 56, iconSize: 40),
      // Le cercle de l'icône est un peu plus bas que son centre.
      IgnorePointer(
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              '10',
              textScaler: TextScaler.noScaling,
              style: body(11, 700),
            ),
          ),
        ),
      ),
    ],
  );
}

/// Barre à faire glisser. Le chant n'avance qu'au relâchement.
class SongProgress extends ConsumerStatefulWidget {
  const SongProgress(this.now, this.onSeek, {super.key, this.inline = false});

  /// Les temps de chaque côté de la barre, au lieu de dessous.
  final bool inline;

  final Playback now;
  final ValueChanged<Duration> onSeek;

  @override
  ConsumerState<SongProgress> createState() => _SongProgressState();
}

class _SongProgressState extends ConsumerState<SongProgress> {
  double? _dragged;

  @override
  Widget build(BuildContext context) {
    final length = widget.now.duration;
    final end = max(1.0, length.inMilliseconds.toDouble());
    final heard = widget.now.loading
        ? 0.0
        : (ref.watch(positionProvider).value ?? Duration.zero).inMilliseconds
              .toDouble();
    final shown = (_dragged ?? heard).clamp(0.0, end);
    String text(double value) => clock(Duration(milliseconds: value.round()));
    final slider = SliderTheme(
      data: const SliderThemeData(
        trackHeight: 5,
        activeTrackColor: AppColors.amber,
        inactiveTrackColor: AppColors.line,
        thumbColor: AppColors.text,
        overlayColor: Color(0x33F39A32),
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      ),
      child: Slider(
        value: shown,
        max: end,
        semanticFormatterCallback: (value) =>
            '${text(value)} sur ${clock(length)}',
        onChanged: widget.now.loading || widget.now.failed
            ? null
            : (value) => setState(() => _dragged = value),
        onChangeEnd: (value) {
          widget.onSeek(Duration(milliseconds: value.round()));
          setState(() => _dragged = null);
        },
      ),
    );
    if (widget.inline) {
      Widget time(String value) => ExcludeSemantics(
        child: Text(value, style: body(12.5, 500, AppColors.textSoft)),
      );
      return Row(
        spacing: 10,
        children: [
          time(text(shown)),
          Expanded(child: slider),
          time(clock(length)),
        ],
      );
    }
    return Column(
      children: [
        slider,
        ExcludeSemantics(
          child: Row(
            children: [
              Expanded(child: Text(text(shown), style: body(13, 600))),
              Text(clock(length), style: body(13, 500, AppColors.textSoft)),
            ],
          ),
        ),
      ],
    );
  }
}

class _Voices extends StatelessWidget {
  const _Voices(this.now, this.onChoose);

  final Playback now;
  final ValueChanged<String> onChoose;

  /// Épaisseur des cordes, de la plus fine à la plus grave.
  static const _strings = {
    'FULL': [.8, 1.2, 1.7, 2.2],
    'S': [1.2],
    'A': [2.0],
    'T': [3.0],
    'B': [4.2],
  };

  @override
  Widget build(BuildContext context) {
    final voices = [for (final audio in now.version.audios) audio.part];
    // Cinq voix tiennent sur une ligne. Au-delà, quatre par ligne pour que
    // « Soprano 1 » reste lisible.
    final perLine = voices.length <= 5 ? voices.length : 4;
    return Column(
      spacing: 6,
      children: [
        for (var from = 0; from < voices.length; from += perLine)
          Row(
            spacing: 6,
            children: [
              for (var i = from; i < from + perLine; i++)
                Expanded(
                  child: i < voices.length
                      ? _button(voices[i])
                      : const SizedBox(),
                ),
            ],
          ),
      ],
    );
  }

  Widget _button(Voice voice) {
    final Voice(:code, :name) = voice;
    final on = code == now.audio.voice;
    final color = on ? AppColors.ebony : AppColors.text;
    return Semantics(
      button: true,
      selected: on,
      label: name,
      excludeSemantics: true,
      onTap: () => onChoose(code),
      child: Material(
        color: on ? AppColors.amber : AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onChoose(code),
          child: SizedBox(
            height: 64,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _fit(Text(name, style: body(13.5, 700, color))),
                  const SizedBox(height: 4),
                  SizedBox(
                    height: 14,
                    width: 40,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 2,
                      children: [
                        for (final width
                            in _strings[voice.family] ?? const [2.0])
                          Container(height: width, color: color),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Le nom rétrécit au lieu de déborder sur un petit écran.
  Widget _fit(Widget text) => Flexible(
    child: FittedBox(fit: BoxFit.scaleDown, child: text),
  );
}
