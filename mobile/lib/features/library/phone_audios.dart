import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/loading.dart';
import '../../core/text.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../downloads/downloads.dart';
import '../lists/list_sheets.dart';
import '../player/player.dart';
import '../player/sound.dart';
import 'files.dart';
import 'work_widgets.dart';

/// Tous les audios du téléphone, les derniers arrivés d'abord. Rend celui qu'on
/// a validé, ou un fichier cherché autrement.
class PhoneAudiosPage extends ConsumerStatefulWidget {
  const PhoneAudiosPage({super.key});

  @override
  ConsumerState<PhoneAudiosPage> createState() => _PhoneAudiosPageState();
}

class _PhoneAudiosPageState extends ConsumerState<PhoneAudiosPage>
    with WidgetsBindingObserver {
  List<PhoneAudio>? _audios;
  bool _refused = false;
  bool _asking = false;
  bool _busy = false;
  String _search = '';
  PhoneAudio? _chosen;
  String? _problem;

  late final Sound _sound = ref.read(newSoundProvider)();
  late final StreamSubscription<SoundState> _states;

  /// L'audio qu'on écoute pour vérifier que c'est le bon.
  PhoneAudio? _heard;
  bool _playing = false;

  Device get _device => ref.read(deviceProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _states = _sound.states.listen(_onState);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_states.cancel());
    unawaited(_sound.dispose());
    super.dispose();
  }

  /// L'accès a pu être donné dans les réglages d'Android.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _refused) _load(ask: false);
    if (state == AppLifecycleState.paused) unawaited(_sound.pause());
  }

  void _onState(SoundState sound) {
    if (sound.finished && sound.playing) {
      unawaited(_sound.pause());
      unawaited(_sound.seek(Duration.zero));
    } else if (sound.playing != _playing) {
      setState(() => _playing = sound.playing);
    }
  }

  Future<void> _listen(PhoneAudio audio) async {
    if (_heard == audio) {
      return unawaited(_playing ? _sound.pause() : _sound.play());
    }
    // Deux chants à la fois, on n'entendrait plus rien.
    if (ref.read(playerProvider)?.playing ?? false) {
      unawaited(ref.read(soundProvider).pause());
    }
    setState(() {
      _heard = audio;
      _problem = null;
    });
    try {
      await _sound.pause();
      await _sound.load(Uri.parse(audio.address), Duration.zero);
      if (mounted && _heard == audio) unawaited(_sound.play());
    } on Exception {
      // Un autre audio a été touché entre-temps : rien à dire.
      if (!mounted || _heard != audio) return;
      setState(() {
        _heard = null;
        _problem = 'Impossible d’écouter cet audio.';
      });
    }
  }

  Future<void> _load({bool ask = true}) async {
    if (_asking) return;
    _asking = true;
    try {
      final found = await _device.audios(ask: ask);
      if (!mounted) return;
      setState(() {
        _audios = found;
        _refused = found == null;
        _problem = null;
      });
    } on PlatformException {
      if (mounted) {
        setState(() {
          _audios = const [];
          _problem = 'Impossible de lire la liste des audios.';
        });
      }
    } finally {
      _asking = false;
    }
  }

  Future<void> _take(Future<PickedFile?> Function() get) async {
    unawaited(_sound.pause());
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final file = await get();
      if (file != null && mounted) return Navigator.pop(context, file);
    } on PlatformException {
      _problem = 'Impossible d’ouvrir ce fichier.';
    } on ApiException catch (refused) {
      _problem = refused.message;
    }
    if (mounted) setState(() => _busy = false);
  }

  void _files() =>
      _take(() async => (await pickContent(ref, audio: true)).firstOrNull);

  @override
  Widget build(BuildContext context) {
    final words = normalize(_search).split(' ');
    final shown = [
      for (final audio in _audios ?? const <PhoneAudio>[])
        if (words.every(normalize('${audio.title} ${audio.details}').contains))
          audio,
    ];
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BackHeader(
                'Audios du téléphone',
                onBack: () => Navigator.pop(context),
              ),
              const SizedBox(height: 14),
              if (!_refused) ...[
                SearchField(
                  (text) => setState(() => _search = text),
                  hint: 'Titre, artiste, dossier…',
                ),
                const SizedBox(height: 10),
              ],
              if (_problem case final problem?) ...[
                ErrorPanel(problem),
                const SizedBox(height: 10),
              ],
              Expanded(
                child: _refused
                    ? _permission()
                    : _audios == null
                    ? const Center(child: SoundLoader())
                    : shown.isEmpty
                    ? Center(
                        child: Text(
                          _search.isEmpty
                              ? 'Aucun audio sur ce téléphone.'
                              : 'Aucun audio trouvé.',
                          style: body(15, 400, AppColors.textSoft),
                        ),
                      )
                    // Des milliers d'audios : seuls ceux à l'écran existent.
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (_, index) => _row(shown[index]),
                      ),
              ),
              const SizedBox(height: 8),
              LinkButton(
                'Chercher une vidéo ou un autre fichier',
                _busy ? null : _files,
              ),
              const SizedBox(height: 6),
              AppButton(
                'Valider',
                busy: _busy,
                onPressed: _chosen == null
                    ? null
                    : () => _take(() => _device.copyAudio(_chosen!)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(PhoneAudio audio) {
    final heard = audio == _heard;
    return Column(
      key: ValueKey(audio.address),
      children: [
        Row(
          children: [
            if (audio.usable)
              RoundButton(
                heard && _playing ? 'pause' : 'play',
                '${heard && _playing ? 'Arrêter' : 'Écouter'} ${audio.title}',
                () => _listen(audio),
                color: AppColors.amber,
                iconSize: 20,
              )
            else
              const SizedBox(width: 44),
            const SizedBox(width: 8),
            Expanded(child: _choice(audio)),
          ],
        ),
        if (heard) _Progress(_sound, audio.length),
      ],
    );
  }

  Widget _choice(PhoneAudio audio) => ChoiceRow(
    audio.title,
    audio.usable
        ? [
            if (audio.details.isNotEmpty) audio.details,
            clock(audio.length),
            formatSize(audio.size),
          ].join(' · ')
        : 'Format non accepté',
    _chosen == audio,
    audio.usable && !_busy ? () => setState(() => _chosen = audio) : null,
  );

  Widget _permission() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const InfoPanel('Autorise l’accès à tes audios pour voir la liste.'),
      const SizedBox(height: 14),
      AppButton('Autoriser', secondary: true, onPressed: _load),
      const SizedBox(height: 8),
      LinkButton('Ouvrir les réglages', () => _device.openSettings()),
    ],
  );
}

/// Où en est l'écoute. On peut avancer dans le chant.
class _Progress extends StatelessWidget {
  const _Progress(this.sound, this.length);

  final Sound sound;
  final Duration length;

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: sound.positions,
    builder: (context, _) {
      final at = sound.position > length ? length : sound.position;
      return Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(
              clock(at),
              textAlign: TextAlign.center,
              style: body(12.5, 500, AppColors.textSoft),
            ),
          ),
          Expanded(
            child: Slider(
              inactiveColor: AppColors.surfaceHigh,
              value: at.inMilliseconds.toDouble(),
              max: length.inMilliseconds.toDouble(),
              semanticFormatterCallback: (value) =>
                  clock(Duration(milliseconds: value.round())),
              onChanged: length == Duration.zero
                  ? null
                  : (value) =>
                        sound.seek(Duration(milliseconds: value.round())),
            ),
          ),
        ],
      );
    },
  );
}
