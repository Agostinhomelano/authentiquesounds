import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../library/covers.dart';
import 'player.dart';
import 'player_page.dart';

/// Le lecteur d'un grand écran, toujours en bas : on avance dans le chant
/// sans quitter la page.
class PlayerBar extends ConsumerWidget {
  const PlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(playerProvider);
    if (now == null) return const SizedBox.shrink();
    final player = ref.read(playerProvider.notifier);
    return Material(
      color: AppColors.surfaceHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 6),
          child: Row(
            spacing: 16,
            children: [
              Expanded(flex: 3, child: _song(context, now)),
              Expanded(
                flex: 5,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 10,
                      children: [
                        SkipButton('prev', 'Chant précédent', player.previous),
                        PlayButton(now, player.toggle),
                        SkipButton(
                          'next',
                          'Chant suivant',
                          player.hasNext ? player.next : null,
                        ),
                      ],
                    ),
                    SongProgress(now, player.seek, inline: true),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    RoundButton(
                      'text',
                      'Paroles',
                      () => openPage(context, '/sing'),
                    ),
                    RoundButton(
                      'queue',
                      'File d’attente',
                      () => openPage(context, '/queue'),
                    ),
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _song(BuildContext context, Playback now) => Semantics(
    button: true,
    hint: 'Ouvrir le lecteur',
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => openPage(context, '/player'),
      child: Row(
        children: [
          SongCover(now.work, size: 56, radius: 11),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  now.work.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: body(15, 600),
                ),
                Text(
                  now.failed ? 'Lecture impossible' : now.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: body(
                    13,
                    400,
                    now.failed ? AppColors.error : AppColors.textSoft,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
