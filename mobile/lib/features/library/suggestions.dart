import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/member_fields.dart';
import '../auth/session.dart';
import '../lists/lists.dart';
import '../player/listens.dart';
import 'models.dart';
import 'repository.dart';
import 'work_widgets.dart';

typedef Suggestion = ({Work work, String why});

/// Choisit quelques chants à écouter, avec la raison de chacun. Des règles
/// simples : la voix du membre d'abord, puis ce qu'il aime, puis le nouveau.
///
/// `songs` va du plus récent au plus ancien. `own` : ceux où sa voix a son
/// propre audio.
List<Suggestion> suggest(
  List<Work> songs, {
  required String voice,
  required Set<String> own,
  required Set<String> favorites,
  required Map<String, int> listens,
  int count = 6,
}) {
  // Une catégorie aimée : celle des favoris et des chants écoutés.
  final liked = <String, int>{};
  for (final song in songs) {
    final weight =
        (favorites.contains(song.id) ? 3 : 0) +
        (listens[song.id] ?? 0).clamp(0, 3);
    if (weight > 0 && song.category != null) {
      liked.update(song.category!, (n) => n + weight, ifAbsent: () => weight);
    }
  }
  final most = liked.values.fold(1, (a, b) => a > b ? a : b);
  final rated =
      [
        for (final (index, song) in songs.indexed)
          if (song.audio.isNotEmpty)
            (
              song: song,
              index: index,
              points:
                  (own.contains(song.id) ? 4.0 : 0) +
                  2 * (liked[song.category] ?? 0) / most -
                  // Déjà bien connu : on laisse la place à d'autres.
                  (listens[song.id] ?? 0).clamp(0, 6) * .5,
            ),
      ]..sort((a, b) {
        final order = b.points.compareTo(a.points);
        return order != 0 ? order : a.index.compareTo(b.index);
      });
  return [
    for (final (:song, index: _, points: _) in rated.take(count))
      (
        work: song,
        why: own.contains(song.id)
            ? 'Avec la voix ${voiceNames[voice]}'
            : liked.containsKey(song.category)
            ? 'Parce que tu écoutes : ${song.category}'
            : (listens[song.id] ?? 0) == 0
            ? 'À découvrir'
            : 'À réécouter',
      ),
  ];
}

final suggestionsProvider = FutureProvider.autoDispose<List<Suggestion>>((
  ref,
) async {
  final voice = ref.watch(sessionProvider.select((s) => s.member?.voice ?? ''));
  if (voice.isEmpty) return const [];
  ref.watch(catalogueProvider);
  final library = ref.watch(libraryProvider);
  // Lus une fois : la rangée ne bouge pas pendant qu'on écoute.
  final listens = await ref.read(listensProvider.future);
  final favorites = ref.watch(
    listsProvider.select(
      (all) =>
          all.value
              ?.where((list) => list.isFavorites)
              .firstOrNull
              ?.works
              .join(',') ??
          '',
    ),
  );
  Future<List<Work>> songs(String? voice) async => (await library.works((
    search: '',
    kind: 'AUDIO',
    voice: voice,
    category: null,
    recent: true,
  ), count: 500)).works;
  return suggest(
    await songs(null),
    voice: voice,
    own: {
      if (voice != 'X')
        for (final song in await songs(voice)) song.id,
    },
    favorites: favorites.split(',').toSet(),
    listens: {
      for (final MapEntry(:key, :value) in listens.entries) key: value.length,
    },
  );
});

/// Sur l'accueil : des chants pour ce membre, ou la question de sa voix s'il
/// n'y a jamais répondu.
class ForYou extends ConsumerWidget {
  const ForYou({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider).member;
    // Un ancien serveur ne connaît pas la voix : on ne demande rien.
    if (member == null || !member.json.containsKey('voice')) {
      return const SizedBox.shrink();
    }
    if (member.voice.isEmpty) return const _AskVoice();
    final songs = ref.watch(suggestionsProvider).value ?? const [];
    if (songs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Pour toi', style: body(18, 700)),
          if (member.voice != 'X')
            Text(
              'Selon ta voix : ${voiceNames[member.voice]}',
              style: body(13.5, 400, AppColors.textSoft),
            ),
          const SizedBox(height: 6),
          Columns([
            for (final (:work, :why) in songs)
              WorkRow(work, among: [for (final s in songs) s.work], note: why),
          ]),
        ],
      ),
    );
  }
}

class _AskVoice extends ConsumerStatefulWidget {
  const _AskVoice();

  @override
  ConsumerState<_AskVoice> createState() => _AskVoiceState();
}

class _AskVoiceState extends ConsumerState<_AskVoice> with FormSending {
  String _voice = '';

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Quelle est ta voix ?', style: title(21)),
          const SizedBox(height: 6),
          Text(
            'Pour te proposer des chants selon ta voix.',
            style: body(14, 400, AppColors.textSoft),
          ),
          const SizedBox(height: 14),
          VoiceChoices(_voice, (code) => setState(() => _voice = code)),
          if (error != null) ...[
            const SizedBox(height: 12),
            Text(error!.message, style: body(13, 500, AppColors.error)),
          ],
          const SizedBox(height: 14),
          Snug(
            AppButton(
              'Valider',
              busy: busy,
              onPressed: _voice.isEmpty
                  ? null
                  : () => submit(
                      () => ref.read(sessionProvider.notifier).updateMember({
                        'voice': _voice,
                      }),
                    ),
            ),
          ),
        ],
      ),
    ),
  );
}
