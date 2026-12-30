import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import 'player.dart';

/// Vrai : ce chant s'entend. Faux : il est en pause. Rien : un autre chant.
final nowPlayingProvider = Provider.autoDispose.family<bool?, String>(
  (ref, work) => ref.watch(
    playerProvider.select(
      (now) => now?.work.id == work ? now!.playing || now.loading : null,
    ),
  ),
);

/// De petites barres qui bougent avec le son, et s'arrêtent avec lui.
class SoundBars extends ConsumerWidget {
  const SoundBars({super.key, this.size = 14, this.moving = true});

  final double size;
  final bool moving;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final time = moving && !MediaQuery.disableAnimationsOf(context)
        ? (ref.watch(positionProvider).value ?? Duration.zero).inMilliseconds
        : 0;
    return SizedBox.square(
      dimension: size,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 3; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: size * .24,
              height: size * (.62 + .36 * sin(time / 170 + i * 2.1)),
              decoration: BoxDecoration(
                color: AppColors.amber,
                borderRadius: BorderRadius.circular(size * .1),
              ),
            ),
        ],
      ),
    );
  }
}

/// « En lecture » ou « En pause », sous le titre d'un chant.
class PlayingLabel extends StatelessWidget {
  const PlayingLabel(this.playing, {super.key});

  final bool playing;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 5,
    children: [
      SoundBars(size: 12, moving: playing),
      Text(
        playing ? 'En lecture' : 'En pause',
        style: body(12.5, 700, AppColors.amber),
      ),
    ],
  );
}

/// Pose les barres sur l'image du chant qui est dans le lecteur.
class PlayingCover extends ConsumerWidget {
  const PlayingCover(
    this.work, {
    super.key,
    required this.radius,
    required this.child,
  });

  final String work;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(nowPlayingProvider(work));
    if (playing == null) return child;
    return Stack(
      children: [
        child,
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.ebony.withAlpha(170),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: AppColors.amber, width: 2),
            ),
            child: Center(child: SoundBars(size: 22, moving: playing)),
          ),
        ),
      ],
    );
  }
}

/// Ramène la liste au chant en cours, quand la lecture a avancé pendant qu'on
/// était sur une autre page. Ne bouge jamais sous les yeux de la personne.
class FollowPlaying extends ConsumerStatefulWidget {
  const FollowPlaying(
    this.work, {
    super.key,
    this.arriving = false,
    required this.child,
  });

  final String work;

  /// La liste vient de s'ouvrir : on montre tout de suite le chant en cours.
  final bool arriving;
  final Widget child;

  @override
  ConsumerState<FollowPlaying> createState() => _FollowPlayingState();
}

class _FollowPlayingState extends ConsumerState<FollowPlaying> {
  bool? _visible;
  bool _wasPlaying = false;

  bool get _playing => ref.read(playerProvider)?.work.id == widget.work;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Une page cachée par une autre arrête ses animations.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    final opening = _visible == null;
    _visible = visible;
    if (!visible) {
      _wasPlaying = _playing;
    } else if (opening ? widget.arriving : !_wasPlaying) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _show());
    }
  }

  void _show() {
    if (!mounted || !_playing) return;
    final row = context.findRenderObject();
    // Seulement cette liste : pas les onglets autour.
    final position = Scrollable.maybeOf(context)?.position;
    if (row == null || position == null) return;
    final view = RenderAbstractViewport.of(row);
    final top = view.getOffsetToReveal(row, 0).offset;
    final bottom = view.getOffsetToReveal(row, 1).offset;
    if (position.pixels >= bottom && position.pixels <= top) return;
    position.ensureVisible(
      row,
      alignment: .4,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
