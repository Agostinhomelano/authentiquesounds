import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../library/models.dart';
import '../library/work_widgets.dart';
import '../lists/list_sheets.dart';
import '../lists/lists.dart';
import '../lists/lists_pages.dart';
import 'player.dart';
import 'player_page.dart';

/// Choisit ce chant pour la suite. Sans rien dans le lecteur, il démarre.
void listenLater(
  BuildContext context,
  WidgetRef ref,
  Work work, {
  required bool first,
}) {
  final now = ref.read(playerProvider);
  if (now?.work.id == work.id) {
    return showMessage(context, 'Ce chant est déjà dans le lecteur.');
  }
  ref.read(playerProvider.notifier).enqueue(work.id, first: first);
  if (now == null) return;
  showMessage(
    context,
    first ? 'Ce chant passera juste après.' : 'Ajouté à la file d’attente.',
  );
}

/// Les trois points d'un chant dans une liste.
void openSongOptions(BuildContext context, WidgetRef ref, Work work) =>
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(work.title, style: title(22)),
              const SizedBox(height: 10),
              for (final (icon, label, action) in [
                if (work.audio.isNotEmpty) ...[
                  (
                    'next',
                    'Lire ensuite',
                    () => listenLater(context, ref, work, first: true),
                  ),
                  (
                    'queue',
                    'Ajouter à la file d’attente',
                    () => listenLater(context, ref, work, first: false),
                  ),
                ],
                (
                  'plus',
                  'Ajouter à une liste',
                  () => addToList(context, ref, work),
                ),
              ])
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    Navigator.pop(sheet);
                    action();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    child: Row(
                      children: [
                        AppIcon(icon, color: AppColors.amber),
                        const SizedBox(width: 14),
                        Expanded(child: Text(label, style: body(16, 600))),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

/// Le chant en cours et ceux qui suivent. On les range, on les retire.
class QueuePage extends ConsumerStatefulWidget {
  const QueuePage({super.key});

  @override
  ConsumerState<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends ConsumerState<QueuePage> {
  /// Une longue bibliothèque peut suivre : on montre le début.
  static const _shown = 50;

  /// Gardés pendant une relecture, pour que la page ne clignote pas.
  Map<String, Work> _songs = const {};

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(playerProvider);
    final player = ref.read(playerProvider.notifier);
    final next = player.upcoming.take(_shown).toList();
    final read = ref.watch(listSongsProvider(([...next]..sort()).join(',')));
    if (read.value case final songs?) {
      _songs = {for (final song in songs) song.id: song};
    }
    final songs = [for (final id in next) ?_songs[id]];
    return AppPage(
      children: [
        BackHeader('File d’attente', onBack: () => goBack(context, '/player')),
        const SizedBox(height: 18),
        if (now == null)
          const InfoPanel('Aucun chant en cours de lecture.')
        else ...[
          WorkRow(
            now.work,
            onTap: () => openPage(context, '/player'),
            trailing: const SizedBox.shrink(),
          ),
          const SizedBox(height: 8),
          OrderChoice(player),
          const SizedBox(height: 12),
          Text('À suivre', style: body(18, 700)),
          const SizedBox(height: 6),
          if (next.isEmpty)
            Text(
              'Touche les trois points d’un chant, puis « Lire ensuite ».',
              style: body(15, 400, AppColors.textSoft),
            )
          else if (songs.isEmpty && read.isLoading)
            const LoadingRows()
          else
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: songs.length,
              onReorderItem: (from, to) => player.moveNext(
                songs[from].id,
                before: ([...songs]..removeAt(from)).elementAtOrNull(to)?.id,
              ),
              itemBuilder: (_, index) => EditLine(
                songs[index],
                index,
                () => player.removeNext(songs[index].id),
                onTap: () => player.jumpTo(songs[index].id),
                key: ValueKey(songs[index].id),
              ),
            ),
        ],
      ],
    );
  }
}
