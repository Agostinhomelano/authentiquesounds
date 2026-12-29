import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

bool _still(BuildContext context) => MediaQuery.disableAnimationsOf(context);

/// Des barres qui dansent comme un son, à la place d'un rond qui tourne.
class SoundLoader extends StatefulWidget {
  const SoundLoader({super.key, this.size = 40});

  final double size;

  @override
  State<SoundLoader> createState() => _SoundLoaderState();
}

class _SoundLoaderState extends State<SoundLoader>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: Semantics(
      label: 'Chargement',
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(widget.size * 1.2, widget.size),
          painter: _Bars(
            _still(context) ? const AlwaysStoppedAnimation(.2) : _time,
          ),
        ),
      ),
    ),
  );
}

class _Bars extends CustomPainter {
  _Bars(this.time) : super(repaint: time);

  final Animation<double> time;
  static const _count = 5;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / _count;
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = step * .5;
    for (var i = 0; i < _count; i++) {
      final wave = (sin(2 * pi * (time.value - i / _count)) + 1) / 2;
      final half = size.height * (.12 + .3 * wave);
      final x = step * (i + .5);
      paint.color = Color.lerp(AppColors.honey, AppColors.amber, wave)!;
      canvas.drawLine(
        Offset(x, size.height / 2 - half),
        Offset(x, size.height / 2 + half),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.time != time;
}

/// Une forme qui respire doucement, là où le contenu va arriver.
class Pulse extends StatefulWidget {
  const Pulse({super.key, required this.child});

  final Widget child;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  // Un nombre de fois limité : une image qui n'arrive pas n'use pas la batterie.
  late final _time = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
    lowerBound: .4,
    value: 1,
  )..repeat(reverse: true, count: 40);

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _still(context)
      ? widget.child
      : FadeTransition(opacity: _time, child: widget.child);
}

/// Des lignes vides à la forme des chants, le temps de les lire.
class LoadingRows extends StatelessWidget {
  const LoadingRows({super.key, this.count = 5, this.picture = 56});

  final int count;
  final double picture;

  static Widget _box(double? width, double height, double radius) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(radius),
    ),
  );

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Chargement',
    child: Pulse(
      child: Column(
        children: [
          for (var i = 0; i < count; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  _box(picture, picture, 11),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FractionallySizedBox(
                          widthFactor: i.isEven ? .75 : .6,
                          child: _box(null, 14, 7),
                        ),
                        const SizedBox(height: 9),
                        FractionallySizedBox(
                          widthFactor: i.isEven ? .4 : .5,
                          child: _box(null, 11, 6),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}

/// Fait apparaître son contenu : il monte un peu et devient net.
class Appear extends StatelessWidget {
  const Appear({super.key, required this.child, this.after = 0, this.from = 0});

  final Widget child;

  /// Part de l'animation à attendre avant de commencer, entre 0 et 1.
  final double after;

  /// Grossit depuis cette taille ; 0 : garde sa taille.
  final double from;

  @override
  Widget build(BuildContext context) => _still(context)
      ? child
      : TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 1000),
          curve: Interval(
            after,
            min(1, after + .6),
            curve: Curves.easeOutCubic,
          ),
          builder: (_, value, child) => Opacity(
            opacity: value,
            child: Transform.translate(
              offset: Offset(0, 16 * (1 - value)),
              child: from == 0
                  ? child
                  : Transform.scale(
                      scale: from + (1 - from) * value,
                      child: child,
                    ),
            ),
          ),
          child: child,
        );
}
