import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../player/mini_player.dart';
import 'models.dart';
import 'repository.dart';

class LyricsPage extends ConsumerStatefulWidget {
  const LyricsPage(this.songId, this.resourceId, {super.key});

  final String songId;
  final String resourceId;

  @override
  ConsumerState<LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends ConsumerState<LyricsPage> {
  static const _sizes = [16.0, 18.0, 21.0, 25.0, 30.0, 36.0];
  int _size = 2;

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(workProvider(widget.songId));
    final work = song.value;
    final found = [
      for (final version in work?.versions ?? const <Version>[])
        for (final resource in version.resources)
          if (resource.id == widget.resourceId) (version, resource),
    ].firstOrNull;
    return AppPage(
      bottom: found == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RoundButton(
                        'zout',
                        'Réduire le texte',
                        _size == 0 ? null : () => setState(() => _size--),
                      ),
                      Text('Texte', style: body(14, 600)),
                      RoundButton(
                        'zin',
                        'Agrandir le texte',
                        _size == _sizes.length - 1
                            ? null
                            : () => setState(() => _size++),
                      ),
                    ],
                  ),
                ),
                const MiniPlayer(),
              ],
            ),
      children: [
        BackHeader(
          work?.title ?? 'Paroles',
          subtitle: found == null
              ? null
              : [
                  if (work!.versions.length > 1) found.$1.label,
                  if (found.$2.language.isNotEmpty) found.$2.language,
                  work.byline,
                ].join(' · '),
          onBack: () => goBack(context, '/song/${widget.songId}'),
        ),
        const SizedBox(height: 24),
        if (song.hasError && !song.isLoading)
          ErrorPanel(
            '${song.error}',
            onRetry: () => ref.invalidate(workProvider(widget.songId)),
          )
        else if (work == null)
          const Center(child: CircularProgressIndicator())
        else if (found == null)
          const InfoPanel('Ces paroles ne sont plus publiées.')
        else
          for (final strophe in parseLyrics(found.$2.text))
            Container(
              margin: const EdgeInsets.only(bottom: 22),
              padding: EdgeInsets.only(left: strophe.refrain ? 14 : 0),
              decoration: strophe.refrain
                  ? const BoxDecoration(
                      border: Border(
                        left: BorderSide(color: AppColors.amber, width: 3),
                      ),
                    )
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(strophe.name, style: body(13, 700, AppColors.amber)),
                  const SizedBox(height: 6),
                  Text(
                    strophe.lines,
                    style: body(
                      _sizes[_size],
                      strophe.refrain ? 600 : 400,
                    ).copyWith(height: 1.55),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
