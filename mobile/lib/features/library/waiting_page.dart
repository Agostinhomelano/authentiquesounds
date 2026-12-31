import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../downloads/download_widgets.dart';
import 'files.dart';
import 'outbox.dart';
import 'publish_page.dart';

/// Mène aux ajouts qui attendent le réseau. Absent quand tout est parti.
class WaitingLine extends ConsumerWidget {
  const WaitingLine({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(outboxProvider).value?.songs ?? const [];
    if (songs.isEmpty) return const SizedBox.shrink();
    final stuck = songs.where((song) => song.problem != null).length;
    final count = stuck > 0 ? stuck : songs.length;
    final ink = stuck > 0 ? AppColors.error : AppColors.honey;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => openPage(context, '/waiting'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(
            spacing: 12,
            children: [
              AppIcon(stuck > 0 ? 'warn' : 'up', size: 20, color: ink),
              Expanded(
                child: Text(
                  '$count ${count > 1 ? 'ajouts' : 'ajout'} '
                  '${stuck > 0 ? 'à vérifier' : 'en attente d’envoi'}',
                  style: body(14.5, 600, ink),
                ),
              ),
              AppIcon('right', size: 18, color: ink),
            ],
          ),
        ),
      ),
    );
  }
}

/// Les ajouts gardés sur le téléphone.
class WaitingPage extends ConsumerWidget {
  const WaitingPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final outbox = ref.watch(outboxProvider).value ?? const Outbox();
    return AppPage(
      children: [
        BackHeader(
          'Ajouts en attente',
          onBack: () => goBack(context, '/library'),
        ),
        const SizedBox(height: 18),
        if (outbox.songs.isEmpty)
          const InfoPanel('Tout est envoyé.')
        else
          const InfoPanel(
            'L’envoi se fait tout seul dès le retour de la connexion, quand '
            'l’application est ouverte.',
          ),
        for (final song in outbox.songs) ...[
          const SizedBox(height: 14),
          _SongPanel(
            song,
            key: ValueKey(song.id),
            sent: outbox.sending == song.id ? outbox.part : null,
          ),
        ],
      ],
    );
  }
}

class _SongPanel extends ConsumerWidget {
  const _SongPanel(this.song, {super.key, this.sent});

  final WaitingSong song;

  /// Part envoyée, quand c'est son tour.
  final double? sent;

  Future<void> _answer(BuildContext context, WidgetRef ref) async {
    final outbox = ref.read(outboxProvider.notifier);
    final matches = song.matches;
    if (matches.isEmpty) return outbox.retry(song.id);
    if (matches.any((match) => match['resource'] != null)) {
      final sure = await confirmSame(
        context,
        ApiException('', status: 409, data: {'matches': matches}),
        lyrics: song.items.first.fields['kind'] == 'LYRICS',
      );
      if (sure) await outbox.retry(song.id);
      return;
    }
    final answer = await askSimilar(context, matches);
    if (answer == null) return;
    await outbox.retry(song.id, work: answer.work, unsure: answer.unsure);
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final outbox = ref.read(outboxProvider.notifier);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Retirer cet ajout ?', style: title(21)),
        content: Text(
          'Ce qui n’est pas encore envoyé sera perdu.',
          style: body(14.5, 400, AppColors.textSoft),
        ),
        actions: [
          LinkButton('Garder', () => Navigator.pop(context, false)),
          LinkButton('Retirer', () => Navigator.pop(context, true)),
        ],
      ),
    );
    if (sure == true) await outbox.remove(song.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final question = song.matches.isNotEmpty;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(song.title, style: title(20))),
              if (sent == null)
                RoundButton(
                  'trash',
                  'Retirer ${song.title}',
                  () => _remove(context, ref),
                  color: AppColors.error,
                  iconSize: 20,
                ),
            ],
          ),
          for (final item in song.items)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                [
                  item.name,
                  if (song.places[item.place].label case final label?
                      when song.places.length > 1)
                    label,
                ].join(' · '),
                style: body(14, 400, AppColors.textSoft),
              ),
            ),
          const SizedBox(height: 10),
          if (sent case final sent?) ...[
            Text('Envoi en cours', style: body(13.5, 600, AppColors.honey)),
            const SizedBox(height: 7),
            Bar(sent, height: 6),
          ] else if (song.problem case final problem?) ...[
            Text(
              question ? 'Un contenu proche existe déjà.' : problem,
              style: body(13.5, 600, AppColors.error),
            ),
            LinkButton(
              question ? 'Répondre' : 'Réessayer',
              () => _answer(context, ref),
            ),
          ] else
            Text(
              'En attente de connexion',
              style: body(13.5, 600, AppColors.honey),
            ),
        ],
      ),
    );
  }
}
