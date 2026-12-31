import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../library/covers.dart';
import 'player.dart';
import 'player_page.dart';

/// Petit lecteur, en bas des autres pages. Invisible quand rien n'est chargé.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  /// Pour le bas d'une page. Un grand écran a déjà sa barre de lecture.
  static Widget? under(BuildContext context, WidgetRef ref) =>
      ref.watch(playerProvider) == null || WideScreen.of(context)
      ? null
      : const MiniPlayer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playerProvider);
    if (now == null || WideScreen.of(context)) return const SizedBox.shrink();
    final player = ref.read(playerProvider.notifier);
    return Material(
      color: AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openPage(context, '/player'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 4, 7),
              child: Row(
                children: [
                  SongCover(now.work, size: 44, radius: 10),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Semantics(
                      button: true,
                      hint: 'Ouvrir le lecteur',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            now.work.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: body(14.5, 600),
                          ),
                          Text(
                            now.failed
                                ? 'Lecture impossible'
                                : now.resting && player.at > Duration.zero
                                ? 'Reprendre à ${clock(player.at)}'
                                : now.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: body(
                              12.5,
                              400,
                              now.failed ? AppColors.error : AppColors.textSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  PlayButton(now, player.toggle),
                  if (player.hasNext)
                    SkipButton('next', 'Chant suivant', player.next),
                  RoundButton(
                    'x',
                    'Fermer le lecteur',
                    player.close,
                    color: AppColors.textSoft,
                    iconSize: 18,
                  ),
                ],
              ),
            ),
            _Line(now),
          ],
        ),
      ),
    );
  }
}

/// Où en est le chant : un trait fin, à regarder seulement.
class _Line extends ConsumerWidget {
  const _Line(this.now);

  final Playback now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final length = now.duration.inMilliseconds;
    final heard = now.loading
        ? 0
        : (ref.watch(positionProvider).value ?? Duration.zero).inMilliseconds;
    return ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: LinearProgressIndicator(
          value: length > 0 ? (heard / length).clamp(0.0, 1.0) : 0,
          minHeight: 3,
          color: AppColors.amber,
          backgroundColor: AppColors.line,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}
