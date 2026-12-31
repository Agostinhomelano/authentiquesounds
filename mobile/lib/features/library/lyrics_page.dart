import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/loading.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../player/mini_player.dart';
import 'lyrics_editor.dart';
import 'models.dart';
import 'my_lyrics.dart';
import 'outbox.dart';
import 'repository.dart';
import 'work_widgets.dart';

enum _Show { original, translation, both }

class LyricsPage extends ConsumerStatefulWidget {
  const LyricsPage(this.songId, this.versionId, {super.key});

  final String songId;
  final String versionId;

  @override
  ConsumerState<LyricsPage> createState() => _LyricsPageState();
}

class _LyricsPageState extends ConsumerState<LyricsPage> {
  static const _sizes = [16.0, 18.0, 21.0, 25.0, 30.0, 36.0];
  int _size = 2;
  _Show _show = _Show.original;

  /// Lire la version de tous plutôt que la sienne.
  bool _common = false;

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(workProvider(widget.songId));
    final work = song.value;
    final version = work?.versions
        .where((version) => version.id == widget.versionId)
        .firstOrNull;
    final lyrics = version?.lyrics;
    final member = ref.watch(sessionProvider).member;
    final mine = ref.watch(myLyricsProvider).value;
    final copy = member == null ? null : mine?.of(widget.versionId);
    // Un chant peut n'avoir que mes paroles, ajoutées par moi.
    final own = copy != null && (!_common || lyrics == null);
    // Les mots à montrer : ma version, ou celle de tous.
    final text = own ? copy.text : lyrics?.text ?? '';
    final translation = own ? copy.translation : lyrics?.translation ?? '';
    final ready = work != null && (lyrics != null || copy != null);
    return AppPage(
      bottom: !ready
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
          subtitle: !ready
              ? null
              : [
                  if (work.versions.length > 1) version!.label,
                  if (lyrics != null && lyrics.language.isNotEmpty)
                    lyrics.language,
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
          const SoundLoader()
        else if (!ready)
          const InfoPanel('Ces paroles ne sont plus disponibles.')
        else ...[
          if (copy != null && lyrics != null) ...[
            ChoiceStrip([
              ChoiceButton(
                'Ma version',
                !_common,
                () => setState(() => _common = false),
              ),
              ChoiceButton(
                'Version officielle',
                _common,
                () => setState(() => _common = true),
              ),
            ]),
            const SizedBox(height: 12),
          ],
          if (translation.isNotEmpty) ...[
            ChoiceStrip([
              for (final (show, label) in [
                (_Show.original, _or(lyrics?.language ?? '', 'Original')),
                (
                  _Show.translation,
                  _or(lyrics?.translationLanguage ?? '', 'Traduction'),
                ),
                (_Show.both, 'Les deux'),
              ])
                ChoiceButton(
                  label,
                  _show == show,
                  () => setState(() => _show = show),
                ),
            ]),
            const SizedBox(height: 22),
          ],
          for (final (strophe, translated) in _strophes(text, translation))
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
                  if (translated != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      translated,
                      style: body(
                        _sizes[_size] - 2,
                        400,
                        AppColors.textSoft,
                      ).copyWith(height: 1.5),
                    ),
                  ],
                ],
              ),
            ),
          if (member != null)
            AppButton(
              'Corriger les paroles',
              icon: 'edit',
              secondary: true,
              onPressed: () => _correct(
                work,
                version!.id,
                lyrics,
                text,
                translation,
                forAll: lyrics == null
                    ? member.canPublish
                    : member.isAdministrator ||
                          (mine?.editable.contains(lyrics.id) ?? false),
              ),
            ),
          if (own)
            LinkButton('Supprimer ma version', () async {
              await ref
                  .read(myLyricsProvider.notifier)
                  .remove(widget.versionId);
              if (!context.mounted) return;
              showMessage(context, 'Version supprimée.');
              if (lyrics == null) goBack(context, '/song/${widget.songId}');
            }),
        ],
      ],
    );
  }

  void _correct(
    Work work,
    String version,
    Resource? lyrics,
    String text,
    String translation, {
    required bool forAll,
  }) {
    final mine = ref.read(myLyricsProvider.notifier);
    editLyrics(
      context,
      song: work.title,
      text: text,
      translation: translation,
      actions: [
        if (forAll)
          (
            label: 'Enregistrer pour tous',
            done: null,
            save: (text, translation) async {
              final sent = await mine.saveForAll(
                work,
                version,
                lyrics,
                text,
                translation,
              );
              if (!mounted) return;
              showMessage(
                context,
                sent ? 'Paroles mises à jour pour tous.' : keptMessage,
              );
            },
          ),
        (
          label: forAll ? 'Enregistrer pour moi' : 'Enregistrer',
          done: 'Paroles enregistrées.',
          save: (text, translation) async {
            await mine.save(version, text, translation);
            if (mounted) setState(() => _common = false);
          },
        ),
      ],
    );
  }

  static String _or(String text, String other) => text.isEmpty ? other : text;

  /// Ce qu'on montre, avec la traduction sous chaque strophe pour « Les deux ».
  List<(Strophe, String?)> _strophes(String text, String translation) {
    final original = parseLyrics(text);
    if (translation.isEmpty || _show == _Show.original) {
      return [for (final strophe in original) (strophe, null)];
    }
    final translated = parseLyrics(translation);
    if (_show == _Show.translation) {
      return [for (final strophe in translated) (strophe, null)];
    }
    // Découpages différents : impossible de mettre face à face, l'un suit l'autre.
    return original.length == translated.length
        ? [
            for (final (i, strophe) in original.indexed)
              (strophe, translated[i].lines),
          ]
        : [for (final strophe in original + translated) (strophe, null)];
  }
}
