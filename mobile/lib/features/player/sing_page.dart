import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../library/manage.dart';
import '../library/models.dart';
import '../library/my_lyrics.dart';
import '../library/repository.dart';
import 'player.dart';
import 'player_page.dart';

/// Les paroles pendant l'écoute : la phrase chantée ressort et la page suit.
class SingPage extends ConsumerWidget {
  const SingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playerProvider);
    if (now == null) {
      return AppPage(
        children: [
          BackHeader('Paroles', onBack: () => goBack(context)),
          const SizedBox(height: 24),
          const InfoPanel('Aucun chant en cours de lecture.'),
        ],
      );
    }
    final player = ref.read(playerProvider.notifier);
    // La fiche à jour : les paroles ont pu être calées depuis le début.
    final work = ref.watch(workProvider(now.work.id)).value ?? now.work;
    final version = work.versions.firstWhere(
      (version) => version.id == now.version.id,
      orElse: () => now.version,
    );
    final audio = version.audios.firstWhere(
      (audio) => audio.id == now.audio.id,
      orElse: () => now.audio,
    );
    final copy = ref.watch(sessionProvider).member == null
        ? null
        : ref.watch(myLyricsProvider).value?.of(version.id);
    final words = work.wordsOf(version, mine: copy != null);
    final common = singLines(
      work.wordsOf(version, mine: false).lyrics?.text ?? '',
    );
    final own = singLines(copy?.text ?? '');
    final cues = version.cuesOf(audio);
    // Les siennes d'abord, sauf si seules celles de tous suivent le chant.
    final follows = cues?.lines == own.length || cues?.lines != common.length;
    final lines = own.isNotEmpty && follows ? own : common;
    final timed = cues != null && cues.lines == lines.length ? cues : null;
    final mayTime =
        common.isNotEmpty &&
        (ref
                .watch(rightsProvider(work.id))
                .value
                ?.resources
                .contains(audio.id) ??
            false);
    final line = timed == null
        ? null
        : ref.watch(
            positionProvider.select(
              (at) => timed.lineAt(at.value ?? player.at),
            ),
          );
    return _Frame(
      title: work.title,
      subtitle: now.subtitle,
      leading: RoundButton(
        'down',
        'Fermer les paroles',
        () => goBack(context, '/player'),
      ),
      trailing: RoundButton(
        'text',
        'Traduction et taille du texte',
        () => openPage(context, '/song/${work.id}/lyrics/${words.id}'),
      ),
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mayTime && lines.isNotEmpty)
            LinkButton(
              timed == null
                  ? 'Faire défiler avec le chant'
                  : 'Refaire le défilement',
              () => openPage(context, '/sing/time'),
            ),
          SongProgress(now, player.seek),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              SkipButton('prev', 'Chant précédent', player.previous),
              PlayButton(now, player.toggle, size: 64),
              SkipButton(
                'next',
                'Chant suivant',
                player.hasNext ? player.next : null,
              ),
            ],
          ),
        ],
      ),
      child: lines.isEmpty
          ? const Center(
              child: InfoPanel('Ce chant n’a pas encore de paroles.'),
            )
          : _Lines(
              key: ValueKey('${audio.id} ${lines.length}'),
              lines,
              line: line,
              plain: timed == null,
              onTap: timed == null
                  ? null
                  : (i) {
                      final time = timed.nearest(i, player.at);
                      if (time != null) unawaited(player.seek(time));
                    },
            ),
    );
  }
}

/// Un dirigeant touche chaque phrase au moment où elle commence. Une seule
/// fois par audio : tout le monde a ensuite les paroles qui défilent.
class TimingPage extends ConsumerStatefulWidget {
  const TimingPage({super.key});

  @override
  ConsumerState<TimingPage> createState() => _TimingPageState();
}

class _TimingPageState extends ConsumerState<TimingPage> {
  /// Le doigt arrive toujours un peu après la voix.
  static const _late = Duration(milliseconds: 200);

  late final Playback? _song = ref.read(playerProvider);
  List<SingLine> _lines = const [];
  List<(Duration, int)> _at = const [];
  bool _started = false;
  bool _saving = false;
  bool _saved = false;

  PlayerController get _player => ref.read(playerProvider.notifier);

  @override
  void initState() {
    super.initState();
    final song = _song;
    if (song == null) return;
    final work = ref.read(workProvider(song.work.id)).value ?? song.work;
    final version = work.versions.firstWhere(
      (version) => version.id == song.version.id,
      orElse: () => song.version,
    );
    _lines = singLines(work.wordsOf(version, mine: false).lyrics?.text ?? '');
    // On part du début, au signal de la personne.
    Future.microtask(() async {
      if (ref.read(playerProvider)?.playing ?? false) await _player.toggle();
      await _player.seek(Duration.zero);
    });
  }

  void _mark(int line) {
    var time = _player.at - _late;
    if (time < Duration.zero) time = Duration.zero;
    setState(() {
      // Revenu en arrière : on recommence à partir d'ici.
      _at = [..._at.where((cue) => cue.$1 < time), (time, line)];
    });
  }

  Future<void> _start() async {
    setState(() => _started = true);
    if (!(ref.read(playerProvider)?.playing ?? false)) await _player.toggle();
  }

  Future<void> _undo() async {
    final last = _at.last.$1;
    setState(() => _at = _at.sublist(0, _at.length - 1));
    // Un peu avant, pour entendre la phrase revenir.
    await _player.seek(last - const Duration(seconds: 3));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(apiProvider).patch('resources/${_song!.audio.id}/', {
        'cues': {
          'lines': _lines.length,
          'at': [
            for (final (time, line) in _at) [time.inMilliseconds, line],
          ],
        },
      });
      try {
        await ref.read(catalogueProvider.notifier).refresh();
      } on ApiException {
        // Enregistré : la fiche se mettra à jour plus tard.
      }
      if (!mounted) return;
      setState(() => _saved = true);
      showMessage(context, 'Les paroles défilent maintenant avec le chant.');
      goBack(context, '/sing');
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showMessage(context, error.message);
    }
  }

  Future<void> _leave() async {
    if (_at.isNotEmpty && !_saved) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text('Quitter sans enregistrer ?', style: title(21)),
          actions: [
            LinkButton('Continuer', () => Navigator.pop(context, false)),
            LinkButton('Quitter', () => Navigator.pop(context, true)),
          ],
        ),
      );
      if (sure != true || !mounted) return;
      setState(() => _saved = true);
    }
    if (mounted) goBack(context, '/sing');
  }

  @override
  Widget build(BuildContext context) {
    final song = _song;
    final now = ref.watch(playerProvider);
    if (song == null || _lines.isEmpty) {
      return AppPage(
        children: [
          BackHeader('Paroles', onBack: () => goBack(context, '/sing')),
          const SizedBox(height: 24),
          const InfoPanel('Lance d’abord un chant qui a des paroles.'),
        ],
      );
    }
    // À la fin, le lecteur passe parfois au chant suivant.
    final here = now?.audio.id == song.audio.id;
    final running = here && now!.playing;
    final over = !here || now!.finished;
    final last = _at.isEmpty ? -1 : _at.last.$2;
    final next = last + 1;
    return PopScope(
      canPop: _at.isEmpty || _saved,
      onPopInvokedWithResult: (left, _) {
        if (!left) unawaited(_leave());
      },
      child: _Frame(
        title: song.work.title,
        subtitle: over
            ? 'Le chant est fini.'
            : 'Touche chaque phrase quand elle commence.',
        leading: RoundButton('x', 'Quitter', _leave),
        trailing: RoundButton(
          'undo',
          'Annuler la dernière phrase',
          _at.isEmpty || !here || _saving ? null : _undo,
          color: _at.isEmpty || !here
              ? AppColors.text.withAlpha(90)
              : AppColors.text,
        ),
        bottom: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            if (here) SongProgress(now!, _player.seek),
            if (over && _at.isNotEmpty)
              AppButton('Enregistrer', onPressed: _save, busy: _saving)
            else ...[
              AppButton(
                !_started
                    ? 'Commencer'
                    : !running
                    ? 'Reprendre'
                    : next < _lines.length
                    ? 'Phrase suivante'
                    : 'Dernière phrase passée',
                onPressed: !_started || !running
                    ? _start
                    : next < _lines.length
                    ? () => _mark(next)
                    : null,
              ),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: AppButton(
                      'Pause',
                      secondary: true,
                      onPressed: running ? _player.toggle : null,
                    ),
                  ),
                  Expanded(
                    child: AppButton(
                      'Enregistrer',
                      secondary: true,
                      busy: _saving,
                      onPressed: _at.isEmpty ? null : _save,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
        child: _Lines(
          _lines,
          line: last < 0 ? null : last,
          onTap: running && !_saving ? _mark : null,
        ),
      ),
    );
  }
}

/// Le fond cuivré, le titre au milieu, les paroles, puis les boutons.
class _Frame extends StatelessWidget {
  const _Frame({
    required this.title,
    required this.subtitle,
    required this.leading,
    required this.trailing,
    required this.child,
    required this.bottom,
  });

  final String title;
  final String subtitle;
  final Widget leading;
  final Widget trailing;
  final Widget child;
  final Widget bottom;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF6B2F12), Color(0xFF7C3A17), Color(0xFF44200F)],
          stops: [0, .55, 1],
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: WideScreen.of(context) ? 860 : 600,
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: Row(
                    children: [
                      leading,
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: body(15, 700),
                            ),
                            Text(
                              subtitle,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: body(13, 500, AppColors.textOnWood),
                            ),
                          ],
                        ),
                      ),
                      trailing,
                    ],
                  ),
                ),
                Expanded(child: child),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
                  child: bottom,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Lines extends StatefulWidget {
  const _Lines(
    this.lines, {
    super.key,
    required this.line,
    required this.onTap,
    this.plain = false,
  });

  final List<SingLine> lines;

  /// La phrase chantée. Vide avant la première.
  final int? line;
  final ValueChanged<int>? onTap;

  /// Sans repères dans le chant : tout se lit pareil.
  final bool plain;

  @override
  State<_Lines> createState() => _LinesState();
}

class _LinesState extends State<_Lines> {
  late final _keys = [for (final _ in widget.lines) GlobalKey()];

  /// La personne lit plus loin : on la laisse faire un moment.
  Timer? _reading;

  @override
  void initState() {
    super.initState();
    _follow(jump: true);
  }

  @override
  void didUpdateWidget(_Lines old) {
    super.didUpdateWidget(old);
    if (old.line != widget.line) _follow();
  }

  @override
  void dispose() {
    _reading?.cancel();
    super.dispose();
  }

  void _follow({bool jump = false}) {
    final line = widget.line;
    if (line == null || line >= _keys.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final place = _keys[line].currentContext;
      if (!mounted || place == null || (_reading?.isActive ?? false)) return;
      unawaited(
        Scrollable.ensureVisible(
          place,
          alignment: .32,
          duration: jump || MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 450),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => NotificationListener(
    onNotification: (UserScrollNotification moved) {
      if (moved.direction != ScrollDirection.idle) {
        _reading?.cancel();
        _reading = Timer(const Duration(seconds: 4), _follow);
      }
      return false;
    },
    // Les phrases s'effacent en douceur en haut et en bas.
    child: ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (area) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.black,
          Colors.black,
          Colors.transparent,
        ],
        stops: [0, .06, .92, 1],
      ).createShader(area),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, line) in widget.lines.indexed)
              _line(i, line, i == widget.line),
          ],
        ),
      ),
    ),
  );

  Widget _line(int i, SingLine line, bool sung) {
    final onTap = widget.onTap;
    final time = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final bright = sung || widget.plain;
    return Semantics(
      key: _keys[i],
      button: onTap != null,
      selected: sung,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap == null ? null : () => onTap(i),
        child: Padding(
          // La place de grandir sans changer de ligne.
          padding: EdgeInsets.fromLTRB(4, line.first && i > 0 ? 24 : 8, 34, 8),
          child: AnimatedScale(
            scale: sung ? 1.08 : 1,
            alignment: Alignment.centerLeft,
            duration: time,
            curve: Curves.easeOut,
            child: AnimatedDefaultTextStyle(
              duration: time,
              style: body(
                WideScreen.of(context) ? 30 : 22,
                700,
                bright ? Colors.white : AppColors.textOnWood.withAlpha(165),
              ).copyWith(height: 1.3),
              child: Text(line.text),
            ),
          ),
        ),
      ),
    );
  }
}
