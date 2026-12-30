import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../library/covers.dart';
import 'player.dart';
import 'player_page.dart';

/// Petit lecteur, en bas des autres pages. Invisible quand rien n'est chargé.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playerProvider);
    if (now == null) return const SizedBox.shrink();
    final player = ref.read(playerProvider.notifier);
    return Material(
      color: AppColors.surfaceHigh,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => openPage(context, '/player'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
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
      ),
    );
  }
}
