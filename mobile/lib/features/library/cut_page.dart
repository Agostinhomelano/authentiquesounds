import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/audio_cut.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../downloads/downloads.dart';
import '../player/player.dart';
import '../player/sound.dart';
import 'files.dart';
import 'phone_audios.dart';

/// Ce qu'on garde d'un son : du début à la fin, sauf les passages retirés.
class Cut {
  const Cut(this.from, this.to, [this.removed = const []]);

  final Duration from;
  final Duration to;

  /// Dans l'ordre, sans se toucher.
  final List<Span> removed;

  List<Span> get kept {
    final spans = <Span>[];
    var at = from;
    for (final gap in removed) {
      if (gap.from >= to) break;
      if (gap.from > at) spans.add((from: at, to: gap.from));
      if (gap.to > at) at = gap.to;
    }
    if (at < to) spans.add((from: at, to: to));
    return spans;
  }

  Duration get length =>
      kept.fold(Duration.zero, (sum, span) => sum + span.to - span.from);

  /// Retire un passage. S'il en touche d'autres, ils n'en font plus qu'un.
  Cut without(Span gap) {
    var (:from, :to) = gap;
    final others = <Span>[];
    for (final other in removed) {
      if (other.to < from || other.from > to) {
        others.add(other);
      } else {
        if (other.from < from) from = other.from;
        if (other.to > to) to = other.to;
      }
    }
    others
      ..add((from: from, to: to))
      ..sort((a, b) => a.from.compareTo(b.from));
    return Cut(this.from, this.to, others);
  }

  Cut restore(Span gap) =>
      Cut(from, to, [...removed.where((other) => other != gap)]);
}

/// Un son choisi. `source` ne change jamais ; `file` est ce qui partira.
class ChosenSound {
  const ChosenSound(this.source, this.info, {PickedFile? file, this.cut})
    : file = file ?? source;

  final PickedFile source;

  /// Vide si le fichier ne se lit pas ici : il peut partir, pas se couper.
  final AudioInfo? info;
  final PickedFile file;
  final Cut? cut;

  Duration? get length => cut?.length ?? info?.length;
  bool get tooHeavy => file.size > mostAudio;
}

const _unready = ApiException(
  'Impossible de préparer ce fichier. Vérifie la place libre du téléphone.',
  status: 400,
);

/// Laisse choisir un audio ou une vidéo. De la vidéo, on ne garde que le son.
Future<ChosenSound?> pickSound(BuildContext context, WidgetRef ref) async {
  final tools = ref.read(audioToolsProvider);
  final picked = await Navigator.of(context, rootNavigator: true)
      .push<PickedFile>(
        MaterialPageRoute(builder: (_) => const PhoneAudiosPage()),
      );
  if (picked == null) return null;
  final dot = picked.name.lastIndexOf('.');
  final name = dot < 1 ? picked.name : picked.name.substring(0, dot);
  try {
    final info = await tools.read(picked.path);
    if (!info.video) return ChosenSound(picked, info);
    final path = '${picked.path}.${info.extension}';
    await tools.cut(picked.path, path, [
      (from: Duration.zero, to: info.length),
    ]);
    // Notre copie de la vidéo, souvent lourde. L'original reste où il est.
    File(picked.path).deleteSync();
    return ChosenSound((
      path: path,
      name: '$name.${info.extension}',
      size: File(path).lengthSync(),
    ), info);
  } on AudioRefused catch (refused) {
    final known = const {
      'mp3',
      'm4a',
      'wav',
    }.contains(picked.name.substring(dot + 1).toLowerCase());
    if (known) return ChosenSound(picked, null);
    throw ApiException(refused.message, status: 400);
  } on FileSystemException {
    throw _unready;
  }
}

/// Le son choisi, sa durée, son poids, et de quoi le couper.
class SoundChoice extends StatelessWidget {
  const SoundChoice(this.sound, this.onCut, {super.key});

  final ChosenSound sound;
  final ValueChanged<ChosenSound>? onCut;

  Future<void> _open(BuildContext context) async {
    final cut = await Navigator.of(
      context,
      rootNavigator: true,
    ).push<ChosenSound>(MaterialPageRoute(builder: (_) => CutPage(sound)));
    if (cut != null) onCut?.call(cut);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        [
          sound.file.name,
          if (sound.length case final length?) clock(length),
          formatSize(sound.file.size),
        ].join(' · '),
        style: body(14, 500, AppColors.textSoft),
      ),
      if (sound.info?.video ?? false) ...[
        const SizedBox(height: 4),
        Text(
          'Seul le son de la vidéo est gardé.',
          style: body(13.5, 400, AppColors.textSoft),
        ),
      ],
      if (sound.tooHeavy) ...[
        const SizedBox(height: 10),
        ErrorPanel(
          sound.info == null
              ? 'Fichier trop lourd : 50 Mo maximum.'
              : 'Fichier trop lourd : 50 Mo maximum. Coupe-le pour l’alléger.',
        ),
      ],
      if (sound.info != null) ...[
        const SizedBox(height: 10),
        AppButton(
          sound.cut == null ? 'Couper' : 'Modifier la coupe',
          icon: 'cut',
          secondary: true,
          onPressed: onCut == null ? null : () => _open(context),
        ),
      ],
    ],
  );
}

String _precise(Duration time) =>
    '${clock(time)},${time.inMilliseconds % 1000 ~/ 100}';

/// Coupe un son : le début, la fin, et les passages gênants. L'écoute saute ce
/// qui est retiré. Rien ne change avant « Valider ».
class CutPage extends ConsumerStatefulWidget {
  const CutPage(this.sound, {super.key});

  final ChosenSound sound;

  @override
  ConsumerState<CutPage> createState() => _CutPageState();
}

class _CutPageState extends ConsumerState<CutPage> {
  static const _step = Duration(milliseconds: 500);
  static const _least = Duration(seconds: 1);

  late final Sound _sound = ref.read(newSoundProvider)();
  late final Duration _end = widget.sound.info!.length;
  late final Cut _before = widget.sound.cut ?? Cut(Duration.zero, _end);
  late Cut _cut = _before;
  late final _at = ValueNotifier(_cut.from);

  late final StreamSubscription<SoundState> _states;
  Timer? _follow;
  bool _playing = false;
  bool _busy = false;
  String? _problem;

  /// Début du passage qu'on est en train de marquer.
  Duration? _mark;

  @override
  void initState() {
    super.initState();
    _states = _sound.states.listen(_onState);
    // Deux chants à la fois, on n'entendrait plus rien.
    if (ref.read(playerProvider)?.playing ?? false) {
      unawaited(ref.read(soundProvider).pause());
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _follow?.cancel();
    unawaited(_states.cancel());
    unawaited(_sound.dispose());
    _at.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _sound.load(Uri.file(widget.sound.source.path), _cut.from);
    } on Exception {
      if (mounted) {
        setState(() => _problem = 'Impossible d’écouter ce fichier.');
      }
    }
  }

  void _onState(SoundState sound) {
    if (sound.finished && sound.playing) return _rewind();
    if (sound.playing == _playing) return;
    setState(() => _playing = sound.playing);
    _follow?.cancel();
    // Souvent : on ne doit presque rien entendre d'un passage retiré.
    if (_playing) {
      _follow = Timer.periodic(
        const Duration(milliseconds: 40),
        (_) => _advance(),
      );
    }
  }

  void _rewind() {
    unawaited(_sound.pause());
    _seek(_cut.from);
  }

  void _advance() {
    final now = _sound.position;
    if (now >= _cut.to) return _rewind();
    for (final gap in _cut.removed) {
      if (now >= gap.from && now < gap.to) {
        return gap.to >= _cut.to ? _rewind() : _seek(gap.to);
      }
    }
    _at.value = now;
  }

  void _seek(Duration time) {
    _at.value = time < Duration.zero
        ? Duration.zero
        : time > _end
        ? _end
        : time;
    unawaited(_sound.seek(_at.value));
  }

  /// La personne se déplace : l'aide affichée a servi.
  void _go(Duration time) {
    if (_problem != null) setState(() => _problem = null);
    _seek(time);
  }

  void _toggle() {
    if (_playing) {
      unawaited(_sound.pause());
      return;
    }
    if (_at.value < _cut.from || _at.value >= _cut.to) _seek(_cut.from);
    unawaited(_sound.play());
  }

  void _change(Cut cut, Duration hear) {
    if (cut.length < _least) {
      return setState(() => _problem = 'Garde au moins une seconde de son.');
    }
    setState(() {
      _cut = cut;
      _problem = null;
    });
    _seek(hear < cut.from ? cut.from : hear);
  }

  void _moveStart(Duration time) {
    if (time < Duration.zero) time = Duration.zero;
    _change(Cut(time, _cut.to, _cut.removed), time);
  }

  void _moveEnd(Duration time) {
    if (time > _end) time = _end;
    // On écoute comment ça finit.
    _change(
      Cut(_cut.from, time, _cut.removed),
      time - const Duration(seconds: 3),
    );
  }

  void _moveGap(Span old, Span now) {
    if (now.from < Duration.zero) now = (from: Duration.zero, to: now.to);
    if (now.to > _end) now = (from: now.from, to: _end);
    if (now.to - now.from < const Duration(milliseconds: 100)) return;
    _change(
      _cut.restore(old).without(now),
      now.from - const Duration(seconds: 2),
    );
  }

  void _marked() {
    final mark = _mark;
    final now = _at.value;
    if (mark == null) return setState(() => _mark = now);
    final gap = now < mark ? (from: now, to: mark) : (from: mark, to: now);
    if (gap.to - gap.from < const Duration(milliseconds: 100)) {
      return setState(
        () => _problem = 'Avance jusqu’à la fin du passage à retirer.',
      );
    }
    setState(() => _mark = null);
    _change(_cut.without(gap), gap.from - const Duration(seconds: 2));
  }

  Future<void> _save() async {
    final ChosenSound(:source, :info) = widget.sound;
    final kept = _cut.kept;
    unawaited(_sound.pause());
    // Tout est gardé : le fichier part comme il est.
    if (kept.length == 1 && _cut.length == _end) {
      return Navigator.pop(context, ChosenSound(source, info));
    }
    setState(() => _busy = true);
    try {
      final path =
          '${source.path}-${DateTime.now().microsecondsSinceEpoch}'
          '.${info!.extension}';
      await ref.read(audioToolsProvider).cut(source.path, path, kept);
      final file = (
        path: path,
        name: source.name,
        size: File(path).lengthSync(),
      );
      if (!mounted) return;
      Navigator.pop(context, ChosenSound(source, info, file: file, cut: _cut));
    } on AudioRefused catch (refused) {
      if (mounted) setState(() => _problem = refused.message);
    } on FileSystemException {
      if (mounted) setState(() => _problem = _unready.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leave() async {
    if (_busy) return;
    if (!identical(_cut, _before)) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Quitter sans valider ?', style: title(21)),
          content: Text(
            'Cette coupe sera perdue.',
            style: body(14.5, 400, AppColors.textSoft),
          ),
          actions: [
            LinkButton('Continuer', () => Navigator.pop(context, false)),
            LinkButton('Quitter', () => Navigator.pop(context, true)),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final mark = _mark;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (left, _) {
        if (!left) unawaited(_leave());
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: BackHeader(
                  'Couper',
                  subtitle: widget.sound.source.name,
                  onBack: _leave,
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  children: [
                    // Loin des bords : Android y fait revenir en arrière.
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: _Timeline(
                        end: _end,
                        cut: _cut,
                        mark: mark,
                        at: _at,
                        onSeek: _go,
                        onStart: _moveStart,
                        onEnd: _moveEnd,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _controls(),
                    const SizedBox(height: 10),
                    Text(
                      'Durée gardée : ${clock(_cut.length)} sur ${clock(_end)}',
                      textAlign: TextAlign.center,
                      style: body(14, 500, AppColors.textSoft),
                    ),
                    if (_problem case final problem?) ...[
                      const SizedBox(height: 12),
                      ErrorPanel(problem),
                    ],
                    const SizedBox(height: 18),
                    _Edge(
                      'Début',
                      _cut.from,
                      onLess: () => _moveStart(_cut.from - _step),
                      onMore: () => _moveStart(_cut.from + _step),
                    ),
                    _Edge(
                      'Fin',
                      _cut.to,
                      onLess: () => _moveEnd(_cut.to - _step),
                      onMore: () => _moveEnd(_cut.to + _step),
                    ),
                    for (final (index, gap) in _cut.removed.indexed)
                      _gap(index, gap),
                    const SizedBox(height: 16),
                    if (mark != null) ...[
                      Text(
                        'Passage à retirer à partir de ${_precise(mark)}. '
                        'Avance jusqu’à sa fin.',
                        style: body(14, 500, AppColors.honey),
                      ),
                      const SizedBox(height: 10),
                    ],
                    AppButton(
                      mark == null
                          ? 'Retirer un passage à partir d’ici'
                          : 'Retirer jusqu’ici',
                      icon: 'cut',
                      secondary: true,
                      onPressed: _marked,
                    ),
                    if (mark != null)
                      Center(
                        child: LinkButton(
                          'Annuler',
                          () => setState(() {
                            _mark = null;
                            _problem = null;
                          }),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: AppButton(
                  'Valider',
                  busy: _busy,
                  onPressed: mark != null ? null : _save,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _controls() => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      for (final (seconds, label) in const [(-5, '−5 s'), (-1, '−1 s')])
        _jump(seconds, label),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: RoundButton(
          _playing ? 'pause' : 'play',
          _playing ? 'Pause' : 'Écouter le résultat',
          _toggle,
          background: AppColors.amber,
          color: AppColors.ebony,
          size: 60,
        ),
      ),
      for (final (seconds, label) in const [(1, '+1 s'), (5, '+5 s')])
        _jump(seconds, label),
    ],
  );

  Widget _jump(int seconds, String label) => TextButton(
    style: TextButton.styleFrom(
      minimumSize: const Size(50, 48),
      padding: EdgeInsets.zero,
    ),
    onPressed: () => _go(_at.value + Duration(seconds: seconds)),
    child: Text(
      label,
      semanticsLabel: seconds < 0
          ? 'Reculer de ${-seconds} s'
          : 'Avancer de $seconds s',
      style: body(14, 600),
    ),
  );

  Widget _gap(int index, Span gap) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.fromLTRB(14, 4, 4, 8),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Passage retiré ${index + 1}',
                style: body(14.5, 700, AppColors.error),
              ),
            ),
            LinkButton('Remettre', () => _change(_cut.restore(gap), gap.from)),
          ],
        ),
        _Edge(
          'De',
          gap.from,
          onLess: () => _moveGap(gap, (from: gap.from - _step, to: gap.to)),
          onMore: () => _moveGap(gap, (from: gap.from + _step, to: gap.to)),
        ),
        _Edge(
          'À',
          gap.to,
          onLess: () => _moveGap(gap, (from: gap.from, to: gap.to - _step)),
          onMore: () => _moveGap(gap, (from: gap.from, to: gap.to + _step)),
        ),
      ],
    ),
  );
}

/// Un instant, réglé par demi-secondes.
class _Edge extends StatelessWidget {
  const _Edge(
    this.label,
    this.time, {
    required this.onLess,
    required this.onMore,
  });

  final String label;
  final Duration time;
  final VoidCallback onLess;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label, style: body(15, 600))),
      RoundButton('minus', '$label plus tôt', onLess, iconSize: 18),
      SizedBox(
        width: 66,
        child: Text(
          _precise(time),
          textAlign: TextAlign.center,
          style: body(15, 600, AppColors.honey),
        ),
      ),
      RoundButton('plus', '$label plus tard', onMore, iconSize: 18),
    ],
  );
}

/// La bande du chant : on touche pour écouter de là, on tire les poignées pour
/// changer le début et la fin.
class _Timeline extends StatefulWidget {
  const _Timeline({
    required this.end,
    required this.cut,
    required this.mark,
    required this.at,
    required this.onSeek,
    required this.onStart,
    required this.onEnd,
  });

  final Duration end;
  final Cut cut;
  final Duration? mark;
  final ValueNotifier<Duration> at;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration> onStart;
  final ValueChanged<Duration> onEnd;

  @override
  State<_Timeline> createState() => _TimelineState();
}

enum _Grip { start, end, head }

class _TimelineState extends State<_Timeline> {
  static const _reach = 26.0;

  _Grip _grip = _Grip.head;
  Duration? _dragged;

  Duration _time(double x, double width) =>
      widget.end * (x / width).clamp(0.0, 1.0);
  double _place(Duration time, double width) =>
      width * time.inMicroseconds / max(1, widget.end.inMicroseconds);

  void _grab(double x, double width) {
    final toStart = (x - _place(widget.cut.from, width)).abs();
    final toEnd = (x - _place(widget.cut.to, width)).abs();
    _grip = min(toStart, toEnd) > _reach
        ? _Grip.head
        : toStart <= toEnd
        ? _Grip.start
        : _Grip.end;
  }

  void _release() {
    final time = _dragged;
    if (time == null) return;
    setState(() => _dragged = null);
    switch (_grip) {
      case _Grip.start:
        widget.onStart(time);
      case _Grip.end:
        widget.onEnd(time);
      case _Grip.head:
        widget.onSeek(time);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final width = box.maxWidth;
      Duration shown(_Grip grip, Duration time) =>
          _grip == grip ? _dragged ?? time : time;
      final (from, to) = (
        shown(_Grip.start, widget.cut.from),
        shown(_Grip.end, widget.cut.to),
      );
      return ValueListenableBuilder(
        valueListenable: widget.at,
        builder: (_, at, _) {
          final head = shown(_Grip.head, at);
          return Column(
            children: [
              // Les boutons font la même chose pour qui ne voit pas la bande.
              ExcludeSemantics(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (tap) =>
                      widget.onSeek(_time(tap.localPosition.dx, width)),
                  onHorizontalDragDown: (drag) =>
                      _grab(drag.localPosition.dx, width),
                  onHorizontalDragUpdate: (drag) => setState(
                    () => _dragged = _time(drag.localPosition.dx, width),
                  ),
                  onHorizontalDragEnd: (_) => _release(),
                  onHorizontalDragCancel: () => setState(() => _dragged = null),
                  child: CustomPaint(
                    size: Size(width, 72),
                    painter: _TimelinePainter(
                      from: _place(from, width),
                      to: _place(to, width),
                      gaps: [
                        for (final gap in widget.cut.removed)
                          (_place(gap.from, width), _place(gap.to, width)),
                      ],
                      mark: switch (widget.mark) {
                        final mark? => _place(mark, width),
                        null => null,
                      },
                      head: _place(head, width),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _precise(switch (_grip) {
                  _Grip.start when _dragged != null => from,
                  _Grip.end when _dragged != null => to,
                  _ => head,
                }),
                style: body(22, 700),
              ),
            ],
          );
        },
      );
    },
  );
}

class _TimelinePainter extends CustomPainter {
  const _TimelinePainter({
    required this.from,
    required this.to,
    required this.gaps,
    required this.mark,
    required this.head,
  });

  final double from;
  final double to;
  final List<(double, double)> gaps;
  final double? mark;
  final double head;

  @override
  void paint(Canvas canvas, Size size) {
    const top = 10.0;
    const bottom = 62.0;
    final paint = Paint();
    void band(double a, double b, Color color) => canvas.drawRect(
      Rect.fromLTRB(a, top, max(b, a + 2), bottom),
      paint..color = color,
    );
    canvas
      ..save()
      ..clipRRect(
        RRect.fromLTRBR(0, top, size.width, bottom, const Radius.circular(10)),
      );
    band(0, size.width, AppColors.surfaceHigh);
    if (to > from) band(from, to, AppColors.copper);
    for (final (a, b) in gaps) {
      band(a, b, AppColors.surfaceHigh);
      canvas.drawLine(
        Offset(a, bottom),
        Offset(max(b, a + 2), top),
        paint
          ..color = AppColors.error
          ..strokeWidth = 2,
      );
    }
    if (mark case final mark?) {
      band(min(mark, head), max(mark, head), const Color(0x99FF9C87));
    }
    canvas.restore();
    for (final x in [from, to]) {
      canvas
        ..drawRRect(
          RRect.fromLTRBR(
            x - 6,
            top - 4,
            x + 6,
            bottom + 4,
            const Radius.circular(6),
          ),
          paint..color = AppColors.amber,
        )
        ..drawLine(
          Offset(x, 29),
          Offset(x, 43),
          paint
            ..color = AppColors.ebony
            ..strokeWidth = 2,
        );
    }
    canvas
      ..drawLine(
        Offset(head, 4),
        Offset(head, 68),
        paint
          ..color = AppColors.text
          ..strokeWidth = 2.5,
      )
      ..drawCircle(Offset(head, 5), 5, paint);
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      from != old.from ||
      to != old.to ||
      mark != old.mark ||
      head != old.head ||
      gaps != old.gaps;
}
