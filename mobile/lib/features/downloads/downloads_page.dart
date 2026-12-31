import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../library/covers.dart';
import '../library/models.dart';
import '../library/repository.dart';
import '../player/mini_player.dart';
import '../player/now_playing.dart';
import '../player/player.dart';
import 'download_widgets.dart';
import 'downloads.dart';

class DownloadsPage extends ConsumerWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final member = ref.watch(sessionProvider).member;
    return AppPage(
      broad: true,
      bottom: MiniPlayer.under(context, ref),
      children: [
        Row(
          children: [
            Expanded(
              child: BackHeader(
                'Téléchargements',
                onBack: () => goBack(context, '/library'),
              ),
            ),
            RoundButton(
              'gear',
              'Paramètres',
              () => openPage(context, '/settings'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (member == null) ...[
          const InfoPanel(
            'Connecte-toi pour télécharger des chants et les écouter sans Internet.',
          ),
          const SizedBox(height: 18),
          AppButton(
            'Se connecter',
            onPressed: () => openPage(context, '/login'),
          ),
        ] else
          ..._content(context, ref),
      ],
    );
  }

  List<Widget> _content(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(downloadsProvider);
    final works = <String, List<Download>>{};
    for (final item in queue.items) {
      (works[item.work] ??= []).add(item);
    }
    final current = [
      for (final MapEntry(:key, :value) in works.entries)
        if (!value.every((item) => item.isDone)) (key, value),
    ];
    final ready = [
      for (final MapEntry(:key, :value) in works.entries)
        if (value.every((item) => item.isDone)) (key, value),
    ].reversed;
    return [
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${formatSize(queue.used)} utilisés',
                  style: body(15.5, 700),
                ),
                Text(
                  'sur ${formatSize(queue.limit)} autorisés',
                  style: body(13.5, 400, AppColors.textSoft),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Bar(queue.used / queue.limit, height: 10),
          ],
        ),
      ),
      const SizedBox(height: 22),
      if (works.isEmpty)
        Text(
          'Aucun téléchargement. Télécharge tes chants pour les écouter sans Internet.',
          style: body(15, 400, AppColors.textSoft),
        ),
      if (current.isNotEmpty) ...[
        Text('En cours', style: body(18, 700)),
        const SizedBox(height: 6),
        Columns([
          for (final (work, items) in current)
            _SongLine(work, items, queue.blocked, key: ValueKey(work)),
        ]),
        const SizedBox(height: 18),
      ],
      if (ready.isNotEmpty) ...[
        Text('Disponibles', style: body(18, 700)),
        const SizedBox(height: 6),
        Columns([
          for (final (work, items) in ready)
            _SongLine(
              work,
              items,
              queue.blocked,
              among: [for (final (id, _) in ready) id],
              key: ValueKey(work),
            ),
        ]),
        const SizedBox(height: 18),
      ],
      if (works.isNotEmpty)
        LinkButton('Tout supprimer', () async {
          if (await confirmErase(
            context,
            'Supprimer tous les téléchargements ?',
          )) {
            await ref.read(downloadsProvider.notifier).removeAll();
          }
        }),
    ];
  }
}

class _SongLine extends ConsumerWidget {
  const _SongLine(
    this.id,
    this.items,
    this.blocked, {
    super.key,
    this.among = const [],
  });

  /// Les chants à enchaîner dans le lecteur.
  final List<String> among;

  final String id;
  final List<Download> items;
  final Blocked? blocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = ref.watch(workProvider(id)).value;
    final playing = ref.watch(nowPlayingProvider(id));
    final transfer = Transfer(items, blocked);
    final done = transfer.status == DownloadStatus.done;
    final name = work?.title ?? 'Chant';
    final ids = {for (final item in items) item.resource};
    final versions = [
      for (final version in work?.versions ?? const <Version>[])
        if (version.resources.any((r) => ids.contains(r.id))) version,
    ];
    final voices = [
      for (final version in versions)
        for (final resource in version.resources)
          if (ids.contains(resource.id)) resource.name,
    ];
    return Row(
      children: [
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              ref.read(playerProvider.notifier).offer(among);
              openPage(context, '/song/$id');
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  PlayingCover(
                    id,
                    radius: 11,
                    child: work == null
                        ? Cover(id, size: 52, radius: 11)
                        : SongCover(work, size: 52, radius: 11),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: body(
                            15.5,
                            600,
                            playing == null ? AppColors.text : AppColors.amber,
                          ),
                        ),
                        if (playing != null) PlayingLabel(playing),
                        if (done)
                          Text(
                            [
                              if (voices.length == 1)
                                voices.single
                              else if (voices.isNotEmpty)
                                '${voices.length} fichiers',
                              transfer.label,
                            ].join(' · '),
                            style: body(13, 500, AppColors.textSoft),
                          )
                        else
                          TransferLine(transfer),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        if (!done)
          TransferButton(transfer, name)
        else
          RoundButton(
            'check',
            'Disponible hors ligne : gérer $name',
            work == null
                ? null
                : () => openDownloads(context, ref, work, versions),
            color: AppColors.amber,
          ),
      ],
    );
  }
}
