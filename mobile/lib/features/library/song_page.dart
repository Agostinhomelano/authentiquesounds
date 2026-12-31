import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/wide.dart';
import '../../core/widgets.dart';
import '../admin/reports_page.dart';
import '../auth/session.dart';
import '../downloads/download_widgets.dart';
import '../lists/heart.dart';
import '../lists/list_sheets.dart';
import '../people/portrait.dart';
import '../player/mini_player.dart';
import '../player/now_playing.dart';
import '../player/player.dart';
import '../player/queue.dart';
import 'covers.dart';
import 'manage.dart';
import 'models.dart';
import 'my_lyrics.dart';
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

  /// Le lecteur est passé à un autre chant : la page le suit.
  @override
  void didUpdateWidget(SongPage old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _version = null;
  }

  void _play(WorkDetail work, Version version, Resource audio) {
    _version = version.id;
    ref.read(playerProvider.notifier).open(work, version, audio);
    openPage(context, '/player');
  }

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(workProvider(widget.id));
    final work = song.value;
    return AppPage(
      wood: 330,
      broad: true,
      bottom: MiniPlayer.under(context, ref),
      onRefresh: () => refreshSongs(context, ref),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            RoundButton(
              'back',
              'Retour',
              () => goBack(context),
              background: AppColors.ebony,
            ),
            if (work != null)
              Row(
                spacing: 8,
                children: [
                  HeartButton(work.id, background: AppColors.ebony),
                  SongMenu(work),
                ],
              ),
          ],
        ),
        const SizedBox(height: 18),
        if (song.hasError && !song.isLoading)
          ErrorPanel(
            '${song.error}',
            onRetry: () => ref.invalidate(workProvider(widget.id)),
          )
        else if (work == null)
          const Padding(padding: EdgeInsets.all(60), child: SoundLoader())
        else
          ..._content(context, work),
      ],
    );
  }

  List<Widget> _content(BuildContext context, WorkDetail work) {
    final roomy = WideScreen.roomy(context);
    // Sans choix, la version qu'on entend.
    final heard = ref.watch(
      playerProvider.select(
        (now) => now?.work.id == work.id ? now!.version.id : null,
      ),
    );
    final version = work.versions.firstWhere(
      (version) => version.id == (_version ?? heard),
      orElse: () => work.versions.first,
    );
    final copies = ref.watch(sessionProvider).member == null
        ? null
        : ref.watch(myLyricsProvider).value;
    final words = work.wordsOf(version, mine: copies?.of(version.id) != null);
    final lyrics = words.lyrics;
    final copy = copies?.of(words.id);
    final onlyLyrics = version.resources.every((r) => r.kind == 'LYRICS');
    final heading = Row(
      children: [
        _Picture(work, size: roomy ? 176 : 128),
        SizedBox(width: roomy ? 24 : 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              if (work.category != null) Pill(work.category!),
              Semantics(
                header: true,
                child: Text(work.title, style: title(roomy ? 38 : 27)),
              ),
              Text(work.byline, style: body(14.5, 500, AppColors.textOnWood)),
            ],
          ),
        ),
      ],
    );
    final actions = [
      if (version.downloadable.isNotEmpty) ...[
        SongDownloadButton(work, version),
        const SizedBox(height: 10),
      ],
      if (work.audio.isNotEmpty && heard == null) ...[
        AppButton(
          'Lire ensuite',
          icon: 'next',
          secondary: true,
          onPressed: () => listenLater(context, ref, work, first: true),
        ),
        const SizedBox(height: 10),
      ],
      AppButton(
        'Ajouter à une liste',
        icon: 'plus',
        secondary: true,
        onPressed: () => addToList(context, ref, work),
      ),
      // Confort seulement : Django revérifie le droit.
      if (ref.watch(sessionProvider).member?.canPublish ?? false) ...[
        const SizedBox(height: 10),
        AppButton(
          'Ajouter une autre version',
          icon: 'plus',
          secondary: true,
          onPressed: () =>
              openPage(context, '/song/${work.id}/add?version=new'),
        ),
      ],
    ];
    final resources = [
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
      if (lyrics != null || copy != null)
        _LyricsCard(
          lyrics,
          copy,
          () => openPage(context, '/song/${work.id}/lyrics/${words.id}'),
        )
      else
        AppButton(
          'Ajouter des paroles',
          icon: 'text',
          secondary: true,
          onPressed: () => addLyrics(context, ref, work, version),
        ),
      const SizedBox(height: 24),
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
            onRead: (score) =>
                openPage(context, '/song/${work.id}/score/${score.id}'),
          ),
        const SizedBox(height: 24),
      ],
    ];
    final about = [
      if (work.description.isNotEmpty) ...[
        Text(work.description, style: body(15, 400, AppColors.textSoft)),
        const SizedBox(height: 24),
      ],
      if (version.resources.isNotEmpty) ...[
        _Contributors(version.resources),
        const SizedBox(height: 10),
        Center(
          child: LinkButton(
            'Signaler un problème',
            () => reportProblem(context, ref, version),
          ),
        ),
      ],
    ];
    if (!roomy) {
      return [
        heading,
        const SizedBox(height: 24),
        ...actions,
        const SizedBox(height: 24),
        ...resources,
        ...about,
      ];
    }
    Widget column(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return [
      heading,
      const SizedBox(height: 32),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 40,
        children: [
          Expanded(child: column(resources)),
          SizedBox(
            width: 320,
            child: column([...actions, const SizedBox(height: 24), ...about]),
          ),
        ],
      ),
    ];
  }
}

/// L'image, que les dirigeants et l'administrateur peuvent changer. Django
/// vérifie que le chant est bien le leur.
class _Picture extends ConsumerWidget {
  const _Picture(this.work, {required this.size});

  final Work work;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cover = SongCover(work, size: size, radius: 18);
    if (!(ref.watch(sessionProvider).member?.canPublish ?? false)) return cover;
    return Stack(
      children: [
        cover,
        Positioned(
          right: 4,
          bottom: 4,
          child: RoundButton(
            'edit',
            'Changer l’image',
            () => changeCover(context, work),
            background: AppColors.ebony,
            iconSize: 19,
          ),
        ),
      ],
    );
  }
}

class _LyricsCard extends StatelessWidget {
  const _LyricsCard(this.lyrics, this.copy, this.onTap);

  final Resource? lyrics;

  /// La version du membre passe devant, comme sur la page des paroles.
  final LyricsCopy? copy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final strophes = parseLyrics(copy?.text ?? lyrics?.text ?? '');
    final verses = strophes.where((s) => !s.refrain).length;
    final parts = [
      if (verses > 0) verses == 1 ? '1 couplet' : '$verses couplets',
      if (strophes.any((s) => s.refrain)) 'refrain',
      if (copy != null)
        'ma version'
      else if (lyrics case final lyrics?) ...[
        if (lyrics.language.isNotEmpty) lyrics.language,
        if (lyrics.translation.isNotEmpty) 'traduction',
      ],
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
  final ValueChanged<Resource> onRead;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    bool has(Resource? resource) =>
        resource != null && watchKept(ref, {resource.id}) == Kept.all;
    final audioKept = has(audio);
    final scoreKept = has(score);
    final pages = score?.pages ?? 0;
    final playing = ref.watch(
      playerProvider.select(
        (now) => now != null && now.audio.id == audio?.id
            ? now.playing || now.loading
            : null,
      ),
    );
    // Un seul choix : le nom l'ouvre aussi. Avec les deux, ce sont les boutons.
    final VoidCallback? onName = switch ((audio, score)) {
      (_?, null) => onPlay,
      (null, final score?) => () => onRead(score),
      _ => null,
    };
    return InkWell(
      onTap: onName,
      borderRadius: BorderRadius.circular(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 58),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    style: body(
                      15.5,
                      600,
                      playing == null ? AppColors.text : AppColors.amber,
                    ),
                  ),
                  if (playing != null) PlayingLabel(playing),
                  Text(
                    [
                      if (audio != null) 'Audio ${audio!.duration}',
                      if (score != null)
                        shared
                            ? 'partition commune'
                            : pages == 1
                            ? 'Partition 1 page'
                            : 'Partition $pages pages',
                    ].join(' · '),
                    style: body(13, 400, AppColors.textSoft),
                  ),
                  if (audioKept || scoreKept)
                    KeptLabel(
                      Kept.all,
                      what: !scoreKept
                          ? 'Audio téléchargé'
                          : audioKept
                          ? 'Audio et partition téléchargés'
                          : 'Partition téléchargée',
                    ),
                ],
              ),
            ),
            if (audio != null) _action('play', 'Écouter $name', onPlay),
            if (audio != null && score != null) const SizedBox(width: 11),
            if (score case final score?)
              _action(
                'sheet',
                scoreKept ? 'Partition $name, téléchargée' : 'Partition $name',
                () => onRead(score),
                fill: scoreKept ? AppColors.kept : AppColors.amber,
              ),
          ],
        ),
      ),
    );
  }

  Widget _action(
    String icon,
    String label,
    VoidCallback onTap, {
    Color fill = AppColors.amber,
  }) => RoundButton(
    icon,
    label,
    onTap,
    background: fill,
    color: AppColors.ebony,
    iconSize: 20,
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
            Row(
              children: [
                Portrait(
                  person['name'] as String,
                  person['photo'] as String?,
                  size: 40,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    [person['name'], person['ministry']].nonNulls.join(', '),
                    style: body(14.5),
                  ),
                ),
              ],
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
