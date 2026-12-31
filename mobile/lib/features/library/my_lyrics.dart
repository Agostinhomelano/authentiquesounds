import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/keys.dart';
import '../../core/storage/database.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import 'lyrics_editor.dart';
import 'models.dart';
import 'outbox.dart';
import 'repository.dart';

/// Des paroles corrigées ou ajoutées par le membre, pour lui seul.
class LyricsCopy {
  const LyricsCopy(this.text, this.translation, {this.deleted = false});

  final String text;
  final String translation;

  /// Retirée ici, mais pas encore sur le serveur.
  final bool deleted;
}

class MyLyrics {
  const MyLyrics({
    this.copies = const {},
    this.waiting = const {},
    this.editable = const {},
  });

  factory MyLyrics.fromJson(Map<String, dynamic> json) {
    Map<String, LyricsCopy> read(String key) => {
      for (final row
          in (json[key] as List? ?? const []).cast<Map<String, dynamic>>())
        row['version'] as String: LyricsCopy(
          row['text'] as String,
          row['translation'] as String,
          deleted: row['deleted'] as bool? ?? false,
        ),
    };
    return MyLyrics(
      copies: read('copies'),
      waiting: read('waiting'),
      editable: {...(json['editable'] as List).cast<String>()},
    );
  }

  /// Ce que le serveur connaît, par version de chant.
  final Map<String, LyricsCopy> copies;

  /// Ce qui attend le réseau pour partir.
  final Map<String, LyricsCopy> waiting;

  /// Paroles que ce membre peut corriger pour tout le monde.
  final Set<String> editable;

  LyricsCopy? of(String version) {
    final copy = waiting[version] ?? copies[version];
    return copy == null || copy.deleted ? null : copy;
  }

  Map<String, dynamic> toJson() {
    List<Object> write(Map<String, LyricsCopy> copies) => [
      for (final MapEntry(:key, value: copy) in copies.entries)
        {
          'version': key,
          'text': copy.text,
          'translation': copy.translation,
          'deleted': copy.deleted,
        },
    ];
    return {
      'copies': write(copies),
      'waiting': write(waiting),
      'editable': [...editable],
    };
  }
}

/// Une correction personnelle se fait aussi sans réseau : elle part dès que le
/// serveur répond.
class MyLyricsController extends AsyncNotifier<MyLyrics> {
  Future<void>? _running;

  ApiClient get _api => ref.read(apiProvider);
  AppDatabase get _db => ref.read(databaseProvider);
  String? get _member => ref.read(sessionProvider).member?.id;

  @override
  Future<MyLyrics> build() async {
    // Une reconnexion envoie ce qui attendait.
    final (member, _) = ref.watch(
      sessionProvider.select((s) => (s.member?.id, s.expired)),
    );
    if (member == null) return const MyLyrics();
    // Le serveur répond : c'est le moment d'envoyer et de relire.
    ref.listen(catalogueCheckedProvider, (_, _) => sync());
    final kept = await _db.readSheet('lyrics:$member');
    if (ref.mounted) Future.microtask(sync);
    return kept == null
        ? const MyLyrics()
        : MyLyrics.fromJson(jsonDecode(kept) as Map<String, dynamic>);
  }

  Future<void> _show(MyLyrics next, String member) async {
    if (!ref.mounted || _member != member) return;
    state = AsyncData(next);
    await _db.keepSheet('lyrics:$member', jsonEncode(next.toJson()));
  }

  Future<void> save(String version, String text, String translation) =>
      _wait(version, LyricsCopy(text, translation));

  Future<void> remove(String version) =>
      _wait(version, const LyricsCopy('', '', deleted: true));

  Future<void> _wait(String version, LyricsCopy copy) async {
    final now = await future;
    final member = _member;
    if (member == null) return;
    await _show(
      MyLyrics(
        copies: now.copies,
        waiting: {...now.waiting, version: copy},
        editable: now.editable,
      ),
      member,
    );
    unawaited(sync());
  }

  Future<void> sync() => _running ??= _sync().whenComplete(() {
    _running = null;
    // Une correction faite pendant l'envoi part à son tour.
    if (_again && ref.mounted) {
      _again = false;
      unawaited(sync());
    }
  });
  bool _again = false;

  Future<void> _sync() async {
    if (!ref.mounted) return;
    final member = _member;
    if (member == null) return;
    try {
      final sent = {...(await future).waiting};
      for (final MapEntry(key: id, value: copy) in sent.entries) {
        final path = 'versions/$id/lyrics/mine/';
        try {
          if (copy.deleted) {
            await _api.delete(path);
          } else {
            await _api.put(path, {
              'text': copy.text,
              'translation': copy.translation,
            });
          }
        } on ApiException catch (error) {
          // Paroles retirées : la correction n'a plus d'objet.
          if (error.status != 404) rethrow;
        }
      }
      final json = await _api.get('lyrics/mine/') as Map<String, dynamic>;
      if (!ref.mounted) return;
      final fresh = MyLyrics.fromJson(json);
      final left = {
        for (final MapEntry(:key, :value) in state.value!.waiting.entries)
          if (!identical(sent[key], value)) key: value,
      };
      _again = left.isNotEmpty;
      await _show(
        MyLyrics(copies: fresh.copies, waiting: left, editable: fresh.editable),
        member,
      );
    } on ApiException {
      // Sans réseau, tout reste sur le téléphone jusqu'à la prochaine fois.
    }
  }

  /// Le même texte renvoyé garde son numéro : il n'est publié qu'une fois.
  (String, String) _sending = ('', '');

  /// Corrige pour tout le monde, ou publie les paroles d'un chant qui n'en a
  /// pas. Faux : sans réseau, les nouvelles paroles attendent sur le téléphone.
  Future<bool> saveForAll(
    Work work,
    String version,
    Resource? lyrics,
    String text,
    String translation,
  ) async {
    if (lyrics != null) {
      await _api.patch('resources/${lyrics.id}/', {
        'text': text,
        'translation': translation,
        if (translation.isEmpty) 'translation_language': '',
      });
    } else {
      final content = jsonEncode([version, text, translation]);
      if (_sending.$1 != content) _sending = (content, newKey());
      final song = WaitingSong(
        id: newKey(),
        title: work.title,
        work: work.id,
        places: [(id: version, label: null)],
        items: [
          WaitingItem(
            key: _sending.$2,
            name: 'Paroles',
            fields: {
              'kind': 'LYRICS',
              'text': text,
              'translation': translation,
            },
            // Le chant est déjà choisi : rien à demander sur les ressemblances.
            sure: true,
          ),
        ],
      );
      try {
        await sendItem(_api, song, song.items.single);
      } on ApiException catch (refused) {
        if (!refused.isOffline) rethrow;
        await ref.read(outboxProvider.notifier).keep(song);
        return false;
      }
    }
    // Sa copie cacherait le nouveau texte.
    if ((await future).of(version) != null) await remove(version);
    try {
      await ref.read(catalogueProvider.notifier).refresh();
    } on ApiException {
      // Enregistré : le texte se mettra à jour plus tard.
    }
    return true;
  }
}

/// Écrire les paroles d'un chant qui n'en a pas. Celles d'un dirigeant ou de
/// l'administrateur vont à tous ; celles d'un choriste restent personnelles.
void addLyrics(
  BuildContext context,
  WidgetRef ref,
  Work work,
  Version version,
) {
  final member = ref.read(sessionProvider).member;
  if (member == null) {
    showMessage(context, 'Connecte-toi pour ajouter des paroles.');
    openPage(context, '/login');
    return;
  }
  final mine = ref.read(myLyricsProvider.notifier);
  editLyrics(
    context,
    title: 'Ajouter des paroles',
    song: work.title,
    text: '',
    translation: '',
    actions: [
      if (member.canPublish)
        (
          label: 'Enregistrer pour tous',
          done: null,
          save: (text, translation) async {
            final sent = await mine.saveForAll(
              work,
              version.id,
              null,
              text,
              translation,
            );
            if (!context.mounted) return;
            showMessage(
              context,
              sent ? 'Paroles ajoutées pour tous.' : keptMessage,
            );
          },
        ),
      (
        label: member.canPublish ? 'Enregistrer pour moi' : 'Enregistrer',
        done: 'Paroles enregistrées.',
        save: (text, translation) => mine.save(version.id, text, translation),
      ),
    ],
  );
}

final myLyricsProvider = AsyncNotifierProvider<MyLyricsController, MyLyrics>(
  MyLyricsController.new,
);
