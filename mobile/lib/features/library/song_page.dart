import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../downloads/download_widgets.dart';
import '../downloads/downloads.dart';
import '../player/mini_player.dart';
import '../player/player.dart';
import 'models.dart';
import 'repository.dart';
import 'work_widgets.dart';

class SongPage extends ConsumerStatefulWidget {
  const SongPage(this.id, {super.key});

  final String id;

  @override
  ConsumerState<SongPage> createState() => _SongPageState();
}

class _SongPageState extends ConsumerState<SongPage> {
  String? _version;

  void _play(WorkDetail work, Version version, Resource audio) {
    ref.read(playerProvider.notifier).open(work, version, audio);
    openPage(context, '/player');
  }

  void _notYet(String what) =>
      showMessage(context, '$what arrive dans la prochaine étape.');

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(workProvider(widget.id));
    final work = song.value;
    return AppPage(
      wood: 330,
      bottom: ref.watch(playerProvider) == null ? null : const MiniPlayer(),
      onRefresh: () => refreshSongs(context, ref),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: RoundButton(
            'back',
            'Retour',
            () => goBack(context),
            background: AppColors.ebony,
          ),
        ),
        const SizedBox(height: 18),
        if (song.hasError && !song.isLoading)
          ErrorPanel(
            '${song.error}',
            onRetry: () => ref.invalidate(workProvider(widget.id)),
          )
        else if (work == null)
          const Padding(
            padding: EdgeInsets.all(60),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          ..._content(context, work),
      ],
    );
  }

  List<Widget> _content(BuildContext context, WorkDetail work) {
    final version = work.versions.firstWhere(
      (version) => version.id == _version,
      orElse: () => work.versions.first,
    );
    final lyrics = version.lyrics;
    final onlyLyrics = version.resources.every((r) => r.kind == 'LYRICS');
    return [
      Row(
        children: [
          Cover(work.id, size: 128, radius: 18),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                if (work.category != null) Pill(work.category!),
                Semantics(
                  header: true,
                  child: Text(work.title, style: title(27)),
                ),
                Text(work.byline, style: body(14.5, 500, AppColors.textOnWood)),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
      if (version.audios.isNotEmpty) ...[
        SongDownloadButton(work, version),
        const SizedBox(height: 24),
      ],
      if (work.versions.length > 1) ...[
        Row(
          children: [
            Expanded(child: Text('Version', style: body(18, 700))),
            Text(
              '${work.versions.length} disponibles',
              style: body(13.5, 500, AppColors.textSoft),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ChoiceStrip([
          for (final item in work.versions)
            ChoiceButton(
              item.label,
              item == version,
              () => setState(() => _version = item.id),
            ),
        ]),
        const SizedBox(height: 24),
      ],
      if (lyrics != null) ...[
        _LyricsCard(
          lyrics,
          () => openPage(context, '/song/${work.id}/lyrics/${lyrics.id}'),
        ),
        const SizedBox(height: 24),
      ],
      if (!onlyLyrics) ...[
        Text('Voix et ressources', style: body(18, 700)),
        const SizedBox(height: 6),
        for (final Voice(:code, :name) in version.voices)
          _VoiceRow(
            name,
            audio: version.find('AUDIO', code),
            score: version.find('SCORE', code),
            common: version.find('SCORE', Voice.main.first.code),
            onPlay: () => _play(work, version, version.find('AUDIO', code)!),
            onRead: () => _notYet('Le lecteur de partitions'),
          ),
        const SizedBox(height: 24),
      ],
      if (work.description.isNotEmpty) ...[
        Text(work.description, style: body(15, 400, AppColors.textSoft)),
        const SizedBox(height: 24),
      ],
      _Contributors(version.resources),
    ];
  }
}

class _LyricsCard extends StatelessWidget {
  const _LyricsCard(this.lyrics, this.onTap);

  final Resource lyrics;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strophes = parseLyrics(lyrics.text);
    final verses = strophes.where((s) => !s.refrain).length;
    final parts = [
      if (verses > 0) verses == 1 ? '1 couplet' : '$verses couplets',
      if (strophes.any((s) => s.refrain)) 'refrain',
      if (lyrics.language.isNotEmpty) lyrics.language,
    ];
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
          child: Row(
            children: [
              const AppIcon('text', color: AppColors.amber),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Lire les paroles', style: body(15.5, 600)),
                    Text(
                      parts.join(' · '),
                      style: body(13, 400, AppColors.textSoft),
                    ),
                  ],
                ),
              ),
              const AppIcon('right', size: 17, color: AppColors.textSoft),
            ],
          ),
        ),
      ),
    );
  }
}

class _VoiceRow extends ConsumerWidget {
  const _VoiceRow(
    this.name, {
    required this.audio,
    required Resource? score,
    required Resource? common,
    required this.onPlay,
    required this.onRead,
  }) : score = score ?? common,
       shared = score == null && common != null;

  final String name;
  final Resource? audio;
  final Resource? score;

  /// Cette voix lit la partition de tout le chœur.
  final bool shared;
  final VoidCallback onPlay;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept =
        ref.watch(sessionProvider).member != null &&
        ref.watch(
          downloadsProvider.select((queue) {
            final items = queue.of(audio?.id ?? '');
            return items.isNotEmpty && items.every((item) => item.isDone);
          }),
        );
    final pages = score?.pages ?? 0;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 58),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(name, style: body(15.5, 600)),
                Text(
                  [
                    audio == null ? 'pas d’audio' : 'Audio ${audio!.duration}',
                    if (kept) 'hors ligne',
                    score == null
                        ? 'pas de partition'
                        : shared
                        ? 'partition commune'
                        : pages == 1
                        ? '1 page'
                        : '$pages pages',
                  ].join(' · '),
                  style: body(13, 400, AppColors.textSoft),
                ),
              ],
            ),
          ),
          _action('play', 'Écouter $name', audio != null, onPlay),
          const SizedBox(width: 11),
          _action('sheet', 'Partition $name', score != null, onRead),
        ],
      ),
    );
  }

  Widget _action(String icon, String label, bool on, VoidCallback onTap) => on
      ? RoundButton(
          icon,
          label,
          onTap,
          background: AppColors.amber,
          color: AppColors.ebony,
          iconSize: 20,
        )
      : Semantics(
          label: '$label : non disponible',
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.line, width: 1.5),
            ),
            child: AppIcon(icon, size: 18, color: const Color(0xFF8F7461)),
          ),
        );
}

class _Contributors extends StatelessWidget {
  const _Contributors(this.resources);

  final List<Resource> resources;

  @override
  Widget build(BuildContext context) {
    final people = <String, Map<String, dynamic>>{
      for (final resource in resources)
        '${resource.contributor}': resource.contributor,
    }.values.toList();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 9,
        children: [
          Text(
            people.length == 1 ? 'Contributeur' : 'Contributeurs',
            style: body(16, 700),
          ),
          for (final person in people) ...[
            _line(
              'user',
              [person['name'], person['ministry']].nonNulls.join(', '),
            ),
            if (person['community'] != null)
              _line(
                'church',
                [
                  person['community'],
                  person['district'],
                ].nonNulls.join(', district '),
              ),
          ],
        ],
      ),
    );
  }

  Widget _line(String icon, String text) => Row(
    children: [
      AppIcon(icon, size: 18, color: AppColors.honey),
      const SizedBox(width: 10),
      Expanded(child: Text(text, style: body(14.5))),
    ],
  );
}
