import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/storage/database.dart';
import '../auth/session.dart';
import 'manage.dart';
import 'news.dart';
import 'repository.dart';

const keptMessage = 'Enregistré. L’envoi se fera au retour de la connexion.';

/// Une version du chant : connue de Django, ou seulement nommée.
typedef Place = ({String? id, String? label});

/// Un contenu à envoyer.
class WaitingItem {
  const WaitingItem({
    required this.key,
    required this.name,
    required this.fields,
    this.place = 0,
    this.files = const [],
    this.sure = false,
  });

  WaitingItem.fromJson(Map<String, dynamic> json, String folder)
    : key = json['key'] as String,
      name = json['name'] as String,
      fields = (json['fields'] as Map).cast(),
      place = json['place'] as int,
      sure = json['sure'] as bool,
      files = [
        for (final file in (json['files'] as List).cast<Map<String, dynamic>>())
          (
            path: '$folder/${file['kept']}',
            name: file['name'] as String,
            size: file['size'] as int,
          ),
      ];

  /// Django reconnaît cette clé : renvoyé, le contenu n'est publié qu'une fois.
  final String key;
  final String name;

  /// Ce que Django reçoit pour ce contenu seul.
  final Map<String, String> fields;

  /// Sa version, dans [WaitingSong.places].
  final int place;
  final List<PickedFile> files;

  /// La personne a répondu : c'est bien autre chose.
  final bool sure;

  WaitingItem _with({List<PickedFile>? files, bool? sure}) => WaitingItem(
    key: key,
    name: name,
    fields: fields,
    place: place,
    files: files ?? this.files,
    sure: sure ?? this.sure,
  );

  Map<String, dynamic> toJson() => {
    'key': key,
    'name': name,
    'fields': fields,
    'place': place,
    'sure': sure,
    'files': [
      for (final file in files)
        {'kept': _nameOf(file.path), 'name': file.name, 'size': file.size},
    ],
  };
}

String _nameOf(String path) => path.split(RegExp(r'[/\\]')).last;

/// Un chant et ses contenus, dans l'ordre d'envoi.
class WaitingSong {
  const WaitingSong({
    required this.id,
    required this.title,
    required this.items,
    this.sheet = const {},
    this.work,
    this.places = const [(id: null, label: null)],
    this.unsure = false,
    this.problem,
    this.matches = const [],
  });

  WaitingSong.fromJson(Map<String, dynamic> json, String folder)
    : id = json['id'] as String,
      title = json['title'] as String,
      sheet = (json['sheet'] as Map).cast(),
      work = json['work'] as String?,
      unsure = json['unsure'] as bool,
      problem = json['problem'] as String?,
      matches = (json['matches'] as List).cast(),
      places = [
        for (final place in (json['places'] as List).cast<Map>())
          (id: place['id'] as String?, label: place['label'] as String?),
      ],
      items = [
        for (final item in json['items'] as List)
          WaitingItem.fromJson(item as Map<String, dynamic>, folder),
      ];

  final String id;
  final String title;

  /// La fiche d'un nouveau chant.
  final Map<String, String> sheet;

  /// Le chant complété, ou créé par le premier envoi.
  final String? work;
  final List<Place> places;

  /// Un administrateur décidera si ce chant existe déjà.
  final bool unsure;
  final List<WaitingItem> items;

  /// Pourquoi il ne part plus : seule la personne peut débloquer.
  final String? problem;

  /// Ce qui lui ressemble, s'il faut répondre à une question.
  final List<Map<String, dynamic>> matches;

  /// Un problème ne reste que s'il est redonné.
  WaitingSong copyWith({
    String? work,
    List<Place>? places,
    bool? unsure,
    List<WaitingItem>? items,
    String? problem,
    List<Map<String, dynamic>> matches = const [],
  }) => WaitingSong(
    id: id,
    title: title,
    sheet: sheet,
    work: work ?? this.work,
    places: places ?? this.places,
    unsure: unsure ?? this.unsure,
    items: items ?? this.items,
    problem: problem,
    matches: matches,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'sheet': sheet,
    'work': work,
    'unsure': unsure,
    'problem': problem,
    'matches': matches,
    'places': [
      for (final place in places) {'id': place.id, 'label': place.label},
    ],
    'items': [for (final item in items) item.toJson()],
  };
}

/// Envoie un contenu, et rend le chant sans lui.
Future<WaitingSong> sendItem(
  ApiClient api,
  WaitingSong song,
  WaitingItem item, {
  void Function(double part)? onSent,
}) async {
  final place = song.places[item.place];
  final answer = await api.uploadFiles(
    'contributions/',
    item.files,
    method: 'POST',
    headers: {'Idempotency-Key': item.key},
    onSent: onSent,
    fields: {
      ...item.fields,
      'rights': 'true',
      if (song.unsure)
        'similar_choice': 'UNSURE'
      else if (item.sure)
        'similar_choice': 'DISTINCT',
      if (place.id case final version?)
        'version': version
      else
        'version_label': ?place.label,
      if (song.work case final work?) 'work': work else ...song.sheet,
    },
  ) as Map<String, dynamic>;
  final version = (answer['resource'] as Map)['version'] as String;
  return song.copyWith(
    work: answer['work'] as String,
    places: [
      for (final (index, other) in song.places.indexed)
        index == item.place ? (id: version, label: other.label) : other,
    ],
    items: _without(song, item),
  );
}

List<WaitingItem> _without(WaitingSong song, WaitingItem item) => [
  for (final other in song.items)
    if (other.key != item.key) other,
];

class Outbox {
  const Outbox({this.songs = const [], this.sending, this.part = 0});

  final List<WaitingSong> songs;

  /// Le chant en cours d'envoi, et la part envoyée de son contenu.
  final String? sending;
  final double part;
}

/// Les ajouts faits sans réseau. Ils restent dans le dossier privé de
/// l'application, séparés pour chaque compte, et partent dans l'ordre dès que le
/// serveur répond. Django vérifie les droits à ce moment-là.
class OutboxController extends AsyncNotifier<Outbox> {
  Future<void>? _running;

  AppDatabase get _db => ref.read(databaseProvider);
  Device get _device => ref.read(deviceProvider);
  String? get _member => ref.read(sessionProvider).member?.id;

  @override
  Future<Outbox> build() async {
    // Une reconnexion envoie ce qui attendait.
    final (member, _) = ref.watch(
      sessionProvider.select((s) => (s.member?.id, s.expired)),
    );
    if (member == null) return const Outbox();
    // Le serveur vient de répondre : c'est le moment d'envoyer.
    ref.listen(catalogueCheckedProvider, (_, _) => sync());
    final catalogue = ref.read(catalogueProvider.notifier);
    final kept = await _db.readSheet('outbox:$member');
    final rows = kept == null ? const [] : jsonDecode(kept) as List;
    final folder = _device.canStore ? await _device.waiting(member) : null;
    final songs = [
      for (final row in rows)
        WaitingSong.fromJson(row as Map<String, dynamic>, folder?.path ?? ''),
    ];
    if (folder != null) {
      // Restes d'un ajout ou d'un retrait interrompu.
      final names = {
        for (final song in songs)
          for (final item in song.items)
            for (final file in item.files) _nameOf(file.path),
      };
      _delete([
        for (final file in folder.listSync().whereType<File>())
          if (!names.contains(_nameOf(file.path))) file.path,
      ]);
    }
    if (songs.isNotEmpty) unawaited(Future(() => reloadSongs(catalogue)));
    return Outbox(songs: songs);
  }

  static void _delete(Iterable<String> paths) {
    for (final path in paths) {
      try {
        File(path).deleteSync();
      } on FileSystemException {
        // Déjà parti, ou encore ouvert : la prochaine ouverture l'effacera.
      }
    }
  }

  static Iterable<String> _paths(WaitingSong? song) => [
    for (final item in song?.items ?? const <WaitingItem>[])
      for (final file in item.files) file.path,
  ];

  Future<void> _show(List<WaitingSong> songs, String member) async {
    state = AsyncData(Outbox(songs: songs));
    await _db.keepSheet(
      'outbox:$member',
      jsonEncode([for (final song in songs) song.toJson()]),
    );
  }

  /// Garde un chant sur le téléphone jusqu'au retour du réseau.
  Future<void> keep(WaitingSong song) async {
    await future;
    final member = _member;
    if (member == null) {
      throw const ApiException('Connecte-toi pour continuer.', status: 401);
    }
    final originals = _paths(song);
    final copies = <String>[];
    final items = <WaitingItem>[];
    if (originals.isEmpty) {
      items.addAll(song.items);
    } else {
      try {
        final folder = await _device.waiting(member);
        for (final item in song.items) {
          final files = <PickedFile>[];
          for (final (index, file) in item.files.indexed) {
            final path = '${folder.path}/${item.key}-$index';
            copies.add(path);
            await File(file.path).copy(path);
            files.add((path: path, name: file.name, size: file.size));
          }
          items.add(item._with(files: files));
        }
      } on FileSystemException {
        _delete(copies);
        throw const ApiException(
          'Impossible de garder ce chant. Vérifie la place libre du téléphone.',
          status: 400,
        );
      }
    }
    if (!ref.mounted || _member != member) return;
    await _show([...state.value!.songs, song.copyWith(items: items)], member);
    // C'étaient les copies temporaires de l'application.
    _delete(originals);
  }

  WaitingSong? _find(String id) =>
      state.value?.songs.where((song) => song.id == id).firstOrNull;

  /// Remplace un chant, ou le retire s'il n'a plus rien à envoyer.
  Future<void> _replace(String id, WaitingSong? next) async {
    final member = _member;
    final before = _find(id);
    if (member == null || before == null) return;
    final left = next != null && next.items.isNotEmpty ? next : null;
    await _show([
      for (final song in state.value!.songs)
        if (song.id != id) song else ?left,
    ], member);
    final still = {..._paths(left)};
    _delete(_paths(before).where((path) => !still.contains(path)));
  }

  Future<void> remove(String id) => _replace(id, null);

  /// Réessaie après un problème. Avec une réponse à la question : le chant à
  /// compléter, un doute, ou bien c'est autre chose.
  Future<void> retry(String id, {String? work, bool unsure = false}) async {
    final song = _find(id);
    if (song == null) return;
    final [first, ...others] = song.items;
    final asked = song.matches.isNotEmpty;
    await _replace(
      id,
      song.copyWith(
        work: work,
        unsure: unsure ? true : null,
        items: [
          asked && work == null && !unsure ? first._with(sure: true) : first,
          ...others,
        ],
      ),
    );
    unawaited(sync());
  }

  Future<void> sync() =>
      _running ??= _sync().whenComplete(() => _running = null);

  Future<void> _sync() async {
    if (!ref.mounted) return;
    await future;
    if (!ref.mounted) return;
    final member = _member;
    final api = ref.read(apiProvider);
    final catalogue = ref.read(catalogueProvider.notifier);
    final skipped = <String>{};
    var arrived = false;
    while (ref.mounted && member != null && _member == member) {
      final song = state.value?.songs
          .where((s) => s.problem == null && !skipped.contains(s.id))
          .firstOrNull;
      if (song == null) break;
      final item = song.items.first;
      void show(double part) {
        if (!ref.mounted || _member != member || state.value == null) return;
        state = AsyncData(
          Outbox(songs: state.value!.songs, sending: song.id, part: part),
        );
      }

      show(0);
      WaitingSong? next;
      var stop = false;
      try {
        next = await sendItem(api, song, item, onSent: show);
        arrived = true;
      } on ApiException catch (refused) {
        final status = refused.status;
        if (status == null || status == 401 || status == 429) {
          stop = true;
        } else if (status >= 500) {
          skipped.add(song.id);
        } else if (refused.code == 'already_published') {
          // Exactement ce contenu, à cette place : il n'y a plus rien à envoyer.
          next = song.copyWith(
            work: refused.data['work'] as String?,
            items: _without(song, item),
          );
        } else {
          next = song.copyWith(
            problem: refused.fields.values.firstOrNull ?? refused.message,
            matches: refused.code == 'similar_found'
                ? (refused.data['matches'] as List).cast()
                : const [],
          );
        }
      }
      // Un autre compte : le même envoi, refait plus tard, sera reconnu.
      if (!ref.mounted || _member != member) break;
      if (next?.work case final work? when next?.problem == null) {
        await ref.read(newsProvider.notifier).mine(work);
        if (!ref.mounted || _member != member) break;
      }
      if (next != null) {
        await _replace(song.id, next);
      } else {
        state = AsyncData(Outbox(songs: state.value!.songs));
      }
      if (stop) break;
    }
    if (arrived) await reloadSongs(catalogue);
  }
}

final outboxProvider = AsyncNotifierProvider<OutboxController, Outbox>(
  OutboxController.new,
);
