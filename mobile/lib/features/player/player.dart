import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/storage/database.dart';
import '../downloads/downloads.dart';
import '../library/models.dart';
import '../library/repository.dart';
import 'sound.dart';

/// Ce qui se joue à la fin d'un chant. Après le dernier, on repart du premier.
enum PlayOrder { normal, repeat, shuffle }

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
    this.resting = false,
    this.realDuration,
  });

  final WorkDetail work;
  final Version version;
  final Resource audio;
  final bool playing;
  final bool loading;
  final bool finished;
  final bool failed;

  /// Retrouvé tel qu'on l'avait laissé : rien n'est encore chargé.
  final bool resting;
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
    resting: resting,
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

  /// Les chants de la liste d'où vient le dernier chant ouvert, dans l'ordre.
  List<String> _offered = const [];

  /// Les chants à enchaîner. Contient toujours celui du lecteur.
  List<String> _queue = const [];

  /// Une liste (bibliothèque, playlist, recherche…) dont on ouvre un chant.
  void offer(Iterable<String> songs) => _offered = songs.toList();

  /// Les chants passés dans le lecteur depuis le dernier chant ouvert.
  final _heard = <String>{};
  bool heard(String work) => _heard.contains(work);

  /// Ceux que la personne a choisis pour la suite : ils passent avant la liste.
  final _picked = <String>{};

  PlayOrder _order = PlayOrder.normal;
  PlayOrder get order => _order;

  /// La file telle qu'elle était avant d'être mélangée.
  List<String> _plain = const [];

  void setOrder(PlayOrder order) {
    final now = state;
    if (order == _order || now == null) return;
    final mixed = _order == PlayOrder.shuffle;
    _order = order;
    if (order == PlayOrder.shuffle) {
      _mix(now.work.id, upcoming.where(_picked.contains).toList());
    } else if (mixed) {
      _unmix(now.work.id);
    }
    state = now.copy();
    _keepSong();
  }

  /// Mélange la file. Les chants choisis par la personne passent d'abord.
  void _mix(String current, List<String> chosen) {
    _plain = _queue;
    final others = [
      for (final id in _queue)
        if (id != current && !chosen.contains(id)) id,
    ]..shuffle(_chance);
    _queue = [current, ...chosen, ...others];
  }

  /// Remet l'ordre d'avant, avec les ajouts et les retraits faits entre-temps.
  void _unmix(String current) {
    final chosen = upcoming.where(_picked.contains).toList();
    final left = _queue.toSet()..removeAll(chosen);
    final queue = [..._plain.where(left.remove), ...left];
    queue.insertAll(queue.indexOf(current) + 1, chosen);
    _queue = queue;
    _plain = const [];
  }

  static final _chance = Random();

  int get _place => _queue.indexOf(state?.work.id ?? '');

  /// Ce qui se jouera après le chant en cours. La file tourne en rond.
  List<String> get upcoming {
    final place = _place;
    return place < 0 ? [] : [..._queue.skip(place + 1), ..._queue.take(place)];
  }

  /// Met un chant juste après celui-ci, ou après ceux déjà choisis.
  void enqueue(String work, {required bool first}) {
    final now = state;
    if (now?.work.id == work) return;
    _picked.add(work);
    if (now == null) {
      _queue = [work];
      _heard
        ..clear()
        ..add(work);
      unawaited(_go([work]));
      return;
    }
    final next = upcoming..remove(work);
    next.insert(first ? 0 : next.takeWhile(_picked.contains).length, work);
    _setNext(next);
  }

  void removeNext(String work) => _setNext(upcoming..remove(work));

  /// Déplace un chant de la suite ; sans `before`, il passe en dernier.
  void moveNext(String work, {String? before}) {
    final next = upcoming..remove(work);
    final place = before == null ? -1 : next.indexOf(before);
    _setNext(next..insert(place < 0 ? next.length : place, work));
  }

  /// Joue tout de suite un chant de la suite.
  Future<void> jumpTo(String work) async {
    final place = _queue.indexOf(work);
    if (place >= 0) await _go([..._queue.skip(place), ..._queue.take(place)]);
  }

  void _setNext(List<String> next) {
    if (_place < 0) return;
    _queue = [_queue[_place], ...next];
    _picked.retainAll(next);
    state = state?.copy();
    _keepSong();
  }

  PlayerMemory? _memory;
  Duration _keptAt = Duration.zero;

  /// Où en est le chant, même s'il n'est pas encore chargé.
  Duration get at => state?.resting ?? false ? _resume : _sound.position;

  /// Retrouve le dernier chant, en pause là où il s'était arrêté. Ne charge
  /// rien : ni bruit, ni forfait. À partir de là, le lecteur retient tout.
  Future<void> restore(PlayerMemory memory) async {
    _memory = memory;
    final kept = await memory.read();
    if (kept == null || !ref.mounted) return;
    final work = await ref.read(libraryProvider).work(kept.work);
    // La personne a déjà lancé autre chose.
    if (work == null || !ref.mounted || state != null || _load > 0) return;
    Playback? found;
    for (final version in work.versions) {
      for (final audio in version.audios) {
        if (audio.id == kept.audio) found = Playback(work, version, audio);
      }
    }
    final same = found != null;
    found ??= _pick(work, null);
    if (found == null) return;
    _queue = kept.queue.contains(work.id) ? kept.queue : [work.id];
    _picked.addAll(kept.picked);
    _order = kept.order;
    _plain = kept.plain;
    _heard.add(work.id);
    _resume = same ? kept.at : Duration.zero;
    state = Playback(
      found.work,
      found.version,
      found.audio,
      loading: false,
      resting: true,
    );
  }

  void _keepSong() {
    final now = state;
    if (now == null) return;
    unawaited(
      _memory?.keepSong((
        work: now.work.id,
        audio: now.audio.id,
        at: Duration.zero,
        queue: _queue,
        picked: [..._picked],
        order: _order,
        plain: _plain,
      )),
    );
    _keepPlace();
  }

  void _keepPlace() {
    final now = state;
    if (now == null) return;
    _keptAt = !_ready ? _resume : _sound.position;
    unawaited(
      _memory?.keepPlace(now.audio.id, now.finished ? Duration.zero : _keptAt),
    );
  }

  bool get hasNext => _place >= 0 && _queue.length > 1;

  Future<void> next() async {
    if (hasNext) await _go(upcoming);
  }

  /// Revient au début du chant, ou au chant d'avant si on vient de commencer.
  Future<void> previous() async {
    if (hasNext && at < const Duration(seconds: 3)) {
      await _go(upcoming.reversed);
    } else {
      await seek(Duration.zero);
    }
  }

  /// Joue le premier de ces chants qui peut s'écouter.
  /// `alone` : c'est l'enchaînement qui le demande, pas la personne.
  Future<void> _go(Iterable<String> songs, {bool alone = false}) async {
    final (load, voice) = (_load, state?.audio.voice);
    final offline = ref.read(networkProvider).value == Network.none;
    Playback? missing;
    for (final id in songs) {
      final work = await ref.read(libraryProvider).work(id);
      if (load != _load || !ref.mounted) return;
      final found = work == null ? null : _pick(work, voice);
      if (found == null) continue;
      if (offline) {
        final kept = await ref.read(keptAudioProvider)(found.audio.id);
        if (load != _load || !ref.mounted) return;
        if (kept == null) {
          missing ??= found;
          continue;
        }
      }
      _heard.add(id);
      return _start(found, Duration.zero, play: true);
    }
    // Rien d'écoutable sans Internet : après un appui, le lecteur le dit.
    if (missing != null && !alone) {
      _heard.add(missing.work.id);
      await _start(missing, Duration.zero, play: true);
    }
    // Aucun autre chant ne peut s'écouter : celui-ci recommence.
    if (missing == null && alone) await _again();
  }

  /// Rejoue le même chant, sans le charger une deuxième fois.
  Future<void> _again() async {
    if (state?.finished ?? false) await toggle();
  }

  /// La même voix si elle existe, sinon le chœur complet, sinon la première.
  static Playback? _pick(WorkDetail work, String? voice) {
    for (final wanted in [?voice, 'FULL', null]) {
      for (final version in work.versions) {
        final audio = wanted == null
            ? version.audios.firstOrNull
            : version.find('AUDIO', wanted);
        if (audio != null) return Playback(work, version, audio);
      }
    }
    return null;
  }

  @override
  Playback? build() {
    _sound = ref.watch(soundProvider);
    final listeners = [
      _sound.states.listen(_onState),
      // Pendant un chargement, c'est lui qui annonce son échec.
      _sound.errors.listen((_) {
        if (_ready) unawaited(_switchSource());
      }),
      _sound.positions.listen((position) {
        // Assez souvent pour reprendre au bon endroit après un arrêt brutal.
        if (_ready && (position - _keptAt).abs() > const Duration(seconds: 5)) {
          _keepPlace();
        }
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
    var ended = false;
    // Pendant un chargement, le module parle encore de l'ancien audio.
    if (now == null || now.failed || !_ready) return;
    if (sound.finished && sound.playing && !now.finished) {
      // À la fin, le module se croit encore en lecture. Une seule fois : en
      // réécoutant, il annonce encore « terminé » pendant un instant.
      unawaited(_sound.pause());
      ended = true;
    }
    state = now.copy(
      playing: sound.playing && !sound.finished,
      loading: sound.loading,
      finished: sound.finished,
    );
    if (sound.playing != now.playing || ended) _keepPlace();
    if (!ended) return;
    if (_order == PlayOrder.repeat) {
      unawaited(_again());
    } else if (hasNext) {
      unawaited(_go(upcoming, alone: true));
    }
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
    final chosen = upcoming.where(_picked.contains).toList()..remove(work.id);
    _queue = _offered.contains(work.id) ? _offered : [work.id];
    if (chosen.isNotEmpty) {
      _queue = [..._queue.where((id) => !chosen.contains(id))];
      _queue.insertAll(_queue.indexOf(work.id) + 1, chosen);
    }
    if (_order == PlayOrder.shuffle) _mix(work.id, chosen);
    _heard
      ..clear()
      ..add(work.id);
    if (now != null && now.audio.sameAs(audio) && !now.failed) {
      state = now.copy();
      _keepSong();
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
      together && !now.finished ? at : Duration.zero,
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
    _picked.remove(next.work.id);
    _keepSong();
    try {
      await _sound.pause();
      if (load != _load) return;
      _kept = !online && await _loadKept(next.audio, position, load);
      if (load != _load) return;
      if (!_kept) {
        final server = await ref.read(apiProvider).address();
        if (load != _load) return;
        await _sound.load(
          Uri.base.resolve('$server${next.audio.url}'),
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
    if (now.failed || now.resting) return retry();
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
    if (now == null || !_ready && !now.resting) return;
    final end = now.duration;
    final place = position < Duration.zero
        ? Duration.zero
        : position > end
        ? end
        : position;
    if (now.resting) {
      _resume = place;
      ref.invalidate(positionProvider);
    } else {
      await _sound.seek(place);
    }
    _keepPlace();
    // L'écran verrouillé compte le temps seul : on lui signale le saut.
    state = state?.copy();
  }

  Future<void> forward() => seek(at + step);
  Future<void> back() => seek(at - step);

  /// Compte fermé : ses fichiers ne servent plus avant la reconnexion.
  Future<void> closeKept() async {
    if (_kept && state != null) await close();
  }

  /// L'application se ferme : le chant reste, prêt à reprendre.
  Future<void> rest() async {
    final now = state;
    if (now == null || now.resting) return;
    _keepPlace();
    _resume = now.finished ? Duration.zero : _keptAt;
    _load++;
    _ready = false;
    state = Playback(
      now.work,
      now.version,
      now.audio,
      loading: false,
      resting: true,
      realDuration: now.realDuration,
    );
    await _sound.stop();
  }

  /// Ferme le lecteur. Le chant reviendra à la prochaine ouverture.
  Future<void> close() async {
    _keepPlace();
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
  final player = ref.read(playerProvider.notifier);
  yield player.at;
  yield* sound.positions.map((_) => player.at);
});

String clock(Duration time) {
  final seconds = time.inSeconds;
  return '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
}

typedef KeptSong = ({
  String work,
  String audio,
  Duration at,
  List<String> queue,
  List<String> picked,
  PlayOrder order,
  List<String> plain,
});

/// Le dernier chant du lecteur, sa position et sa suite, sur cet appareil.
class PlayerMemory {
  const PlayerMemory(this._db);

  final AppDatabase _db;

  Future<KeptSong?> read() async {
    try {
      final song = await _db.readSheet('player');
      if (song == null) return null;
      final json = jsonDecode(song) as Map<String, dynamic>;
      final place = (await _db.readSheet('player-at'))?.split(' ');
      return (
        work: json['work'] as String,
        audio: json['audio'] as String,
        at: Duration(
          milliseconds: place?.first == json['audio']
              ? int.parse(place!.last)
              : 0,
        ),
        queue: (json['queue'] as List).cast<String>(),
        picked: (json['picked'] as List).cast<String>(),
        order: PlayOrder.values.asNameMap()[json['order']] ?? PlayOrder.normal,
        plain: (json['plain'] as List? ?? const []).cast<String>(),
      );
    } on Object {
      return null; // Une mémoire illisible ne bloque pas l'ouverture.
    }
  }

  /// La position se garde à part, avec [keepPlace].
  Future<void> keepSong(KeptSong song) => _keep(
    'player',
    jsonEncode({
      'work': song.work,
      'audio': song.audio,
      'queue': song.queue,
      'picked': song.picked,
      'order': song.order.name,
      'plain': song.plain,
    }),
  );

  /// À part : la position change sans cesse, la suite presque jamais.
  Future<void> keepPlace(String audio, Duration at) =>
      _keep('player-at', '$audio ${at.inMilliseconds}');

  Future<void> _keep(String name, String value) async {
    try {
      await _db.keepSheet(name, value);
    } on Object {
      // Téléphone plein : l'écoute compte plus que son souvenir.
    }
  }
}

/// Relie le lecteur à sa mémoire, à l'ouverture de l'application.
final playerMemoryLinkProvider = Provider<void>((ref) {
  final memory = PlayerMemory(ref.watch(databaseProvider));
  final player = ref.watch(playerProvider.notifier);
  unawaited(Future.microtask(() => player.restore(memory)));
});
