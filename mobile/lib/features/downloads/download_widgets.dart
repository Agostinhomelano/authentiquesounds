import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../library/models.dart';
import 'downloads.dart';

/// Où en sont plusieurs fichiers pris ensemble : une voix, ou tout un chant.
class Transfer {
  Transfer(this.items, this.blocked);

  final List<Download> items;
  final Blocked? blocked;

  int get size => items.fold(0, (sum, item) => sum + item.size);
  int get received => items.fold(0, (sum, item) => sum + item.received);
  double get progress => size == 0 ? 0 : received / size;

  bool _any(DownloadStatus status) =>
      items.any((item) => item.status == status);

  DownloadStatus get status => items.every((item) => item.isDone)
      ? DownloadStatus.done
      : _any(DownloadStatus.running)
      ? DownloadStatus.running
      : _any(DownloadStatus.waiting)
      ? DownloadStatus.waiting
      : _any(DownloadStatus.failed)
      ? DownloadStatus.failed
      : DownloadStatus.paused;

  String get label {
    final (got, whole) = (formatSize(received), formatSize(size));
    final unit = whole.substring(whole.length - 3);
    // « 3,1 sur 4,8 Mo » : l'unité une seule fois.
    final amount =
        '${got.endsWith(unit) ? got.substring(0, got.length - 3) : got} '
        'sur $whole';
    return switch (status) {
      DownloadStatus.done => formatSize(size),
      DownloadStatus.failed =>
        items.map((item) => item.problem).nonNulls.firstOrNull ??
            'Fichier incomplet, à reprendre',
      DownloadStatus.paused => 'En pause · $amount',
      _ => '${blocked?.label ?? 'Téléchargement'} · $amount',
    };
  }
}

/// Texte et barre d'avancement d'un téléchargement.
class TransferLine extends StatelessWidget {
  const TransferLine(this.transfer, {super.key});

  final Transfer transfer;

  @override
  Widget build(BuildContext context) {
    final failed = transfer.status == DownloadStatus.failed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          transfer.label,
          style: body(13, 500, failed ? AppColors.error : AppColors.textSoft),
        ),
        if (!failed) ...[
          const SizedBox(height: 5),
          Bar(transfer.progress, height: 5),
        ],
      ],
    );
  }
}

class Bar extends StatelessWidget {
  const Bar(this.value, {super.key, required this.height});

  final double value;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LinearProgressIndicator(
      value: value.clamp(0, 1),
      minHeight: height,
      borderRadius: BorderRadius.circular(5),
      backgroundColor: AppColors.line,
    ),
  );
}

/// Pause, reprise ou nouvel essai, selon l'état.
class TransferButton extends ConsumerWidget {
  const TransferButton(this.transfer, this.name, {super.key});

  final Transfer transfer;

  /// Le chant ou la voix, pour les lecteurs d'écran.
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.read(downloadsProvider.notifier);
    final resources = {
      for (final item in transfer.items)
        if (!item.isDone) item.resource,
    };
    void all(Future<void> Function(String) action) => resources.forEach(action);
    final (icon, label, action) = switch (transfer.status) {
      DownloadStatus.failed => ('sync', 'Réessayer', downloads.resume),
      DownloadStatus.paused => ('dl', 'Reprendre', downloads.resume),
      _ => ('pause', 'Mettre en pause', downloads.pause),
    };
    return RoundButton(
      icon,
      '$label : $name',
      () => all(action),
      color: AppColors.amber,
    );
  }
}

Future<bool> confirmErase(BuildContext context, String question) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(question, style: title(21)),
        content: Text(
          'Pour le retrouver sans Internet, il faudra le télécharger à nouveau.',
          style: body(14.5, 400, AppColors.textSoft),
        ),
        actions: [
          LinkButton('Garder', () => Navigator.pop(context, false)),
          LinkButton('Effacer', () => Navigator.pop(context, true)),
        ],
      ),
    ) ??
    false;

/// Ouvre le choix des voix, ou la connexion : télécharger demande un compte.
void openDownloads(
  BuildContext context,
  WidgetRef ref,
  WorkDetail work,
  List<Version> versions,
) {
  if (ref.read(sessionProvider).member == null) {
    showMessage(context, 'Connecte-toi pour télécharger.');
    openPage(context, '/login');
    return;
  }
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DownloadSheet(work, versions),
  );
}

class _DownloadSheet extends ConsumerStatefulWidget {
  const _DownloadSheet(this.work, this.versions);

  final WorkDetail work;
  final List<Version> versions;

  @override
  ConsumerState<_DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends ConsumerState<_DownloadSheet> {
  String? _refused;

  Future<void> _add(List<Resource> audios) async {
    setState(() => _refused = null);
    try {
      await ref.read(downloadsProvider.notifier).add(widget.work.id, audios);
    } on DownloadRefused catch (error) {
      if (mounted) setState(() => _refused = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final queue = ref.watch(downloadsProvider);
    // Reste à demander : jamais demandé, en pause ou en échec.
    final left = [
      for (final version in widget.versions)
        for (final audio in version.downloadable)
          if (queue.of(audio.id).isEmpty ||
              queue
                  .of(audio.id)
                  .any(
                    (item) =>
                        item.status == DownloadStatus.paused ||
                        item.status == DownloadStatus.failed,
                  ))
            audio,
    ];
    final size = left.fold(
      0,
      (sum, audio) =>
          sum + audio.size - Transfer([...queue.of(audio.id)], null).received,
    );
    final waitsWifi =
        queue.blocked == Blocked.wifi &&
        queue.items.any((item) => item.status == DownloadStatus.waiting);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text('Garder sur le téléphone', style: title(22)),
            const SizedBox(height: 4),
            Text(widget.work.title, style: body(14, 500, AppColors.textSoft)),
            const SizedBox(height: 12),
            if (_refused case final refused?) ...[
              ErrorPanel(refused),
              const SizedBox(height: 12),
            ],
            if (waitsWifi) ...[
              Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Le téléchargement attend le Wi-Fi, pour ne pas utiliser '
                      'ton forfait.',
                      style: body(14),
                    ),
                    LinkButton('Changer dans les paramètres', () {
                      Navigator.pop(context);
                      openPage(context, '/settings');
                    }),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            for (final version in widget.versions) ...[
              if (widget.versions.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    version.label,
                    style: body(14, 700, AppColors.amber),
                  ),
                ),
              for (final audio in version.downloadable)
                _VoiceDownload(
                  audio,
                  Transfer([...queue.of(audio.id)], queue.blocked),
                  () => _add([audio]),
                ),
            ],
            if (left.length > 1) ...[
              const SizedBox(height: 14),
              AppButton(
                'Tout télécharger · ${formatSize(size)}',
                icon: 'dl',
                onPressed: () => _add(left),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _VoiceDownload extends ConsumerWidget {
  const _VoiceDownload(this.audio, this.transfer, this.onAdd);

  final Resource audio;
  final Transfer transfer;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = audio.name;
    final asked = transfer.items.isNotEmpty;
    final done = asked && transfer.status == DownloadStatus.done;
    void remove() => ref.read(downloadsProvider.notifier).remove(audio.id);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 60),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: body(15.5, 600)),
                if (asked && !done)
                  TransferLine(transfer)
                else
                  Text(
                    '${done ? 'Sur le téléphone · ' : ''}'
                    '${formatSize(audio.size)}',
                    style: body(
                      13,
                      500,
                      done ? AppColors.kept : AppColors.textSoft,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!asked)
            RoundButton(
              'dl',
              'Télécharger $name',
              onAdd,
              color: AppColors.amber,
            )
          else if (done)
            RoundButton('trash', 'Effacer $name', () async {
              if (await confirmErase(context, 'Effacer $name du téléphone ?')) {
                remove();
              }
            }, color: AppColors.textSoft)
          else ...[
            TransferButton(transfer, name),
            RoundButton(
              'x',
              'Annuler $name',
              remove,
              color: AppColors.textSoft,
            ),
          ],
        ],
      ),
    );
  }
}

/// Ce qui est déjà sur le téléphone, parmi des audios et des partitions.
enum Kept {
  none,
  some,
  all;

  static Kept of(DownloadQueue queue, Set<String> resources) {
    final state = <String, bool>{};
    for (final item in queue.items) {
      if (!resources.contains(item.resource)) continue;
      state[item.resource] = (state[item.resource] ?? true) && item.isDone;
    }
    final done = state.values.where((ready) => ready).length;
    return done == 0
        ? none
        : done == resources.length
        ? all
        : some;
  }
}

/// Vert et coché : tout est là. Entouré de vert : une partie seulement.
/// Rien sans compte, car ces fichiers ne s'ouvrent pas.
Kept watchKept(WidgetRef ref, Set<String> resources) =>
    ref.watch(sessionProvider.select((s) => s.member == null))
    ? Kept.none
    : ref.watch(downloadsProvider.select((q) => Kept.of(q, resources)));

/// Petit signe posé sur l'image d'un chant.
class KeptBadge extends StatelessWidget {
  const KeptBadge(this.kept, {super.key, required this.child});

  final Kept kept;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      child,
      if (kept != Kept.none)
        Positioned(
          right: -4,
          bottom: -4,
          child: Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: kept == Kept.all ? AppColors.kept : AppColors.ebony,
              border: Border.all(
                color: kept == Kept.all ? AppColors.ebony : AppColors.kept,
                width: 2,
              ),
            ),
            child: AppIcon(
              kept == Kept.all ? 'check' : 'dl',
              size: 13,
              color: kept == Kept.all ? AppColors.ebony : AppColors.kept,
            ),
          ),
        ),
    ],
  );
}

/// Le même signe en toutes lettres.
class KeptLabel extends StatelessWidget {
  const KeptLabel(this.kept, {super.key});

  final Kept kept;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      AppIcon(
        kept == Kept.all ? 'check' : 'dl',
        size: 14,
        color: AppColors.kept,
      ),
      Flexible(
        child: Text(
          kept == Kept.all ? 'Téléchargé' : 'En partie téléchargé',
          style: body(12.5, 700, AppColors.kept),
        ),
      ),
    ],
  );
}

/// Bouton de la fiche : sa couleur dit si le chant est sur le téléphone.
class SongDownloadButton extends ConsumerWidget {
  const SongDownloadButton(this.work, this.version, {super.key});

  final WorkDetail work;
  final Version version;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = {for (final resource in version.downloadable) resource.id};
    if (ids.isEmpty) return const SizedBox.shrink();
    final kept = watchKept(ref, ids);
    final (:label, :icon) = ref.watch(
      downloadsProvider.select((queue) {
        final items = [
          for (final item in queue.items)
            if (ids.contains(item.resource)) item,
        ];
        if (items.isEmpty || ref.watch(sessionProvider).member == null) {
          return (label: 'Télécharger', icon: 'dl');
        }
        final transfer = Transfer(items, queue.blocked);
        if (transfer.status != DownloadStatus.done) {
          return (
            label: transfer.label,
            icon: transfer.status == DownloadStatus.failed ? 'warn' : 'dl',
          );
        }
        final ready = {for (final item in items) item.resource}.length;
        return kept == Kept.all
            ? (label: 'Téléchargé', icon: 'check')
            : (label: '$ready sur ${ids.length} téléchargés', icon: 'dl');
      }),
    );
    return AppButton(
      label,
      icon: icon,
      secondary: true,
      fill: kept == Kept.all ? AppColors.kept : null,
      ink: switch (kept) {
        Kept.all => AppColors.ebony,
        Kept.some => AppColors.kept,
        Kept.none => null,
      },
      onPressed: () => openDownloads(context, ref, work, [version]),
    );
  }
}

/// Ajoute la ligne « Hors ligne » en haut de la page quand le réseau manque.
class WithOfflineLine extends ConsumerWidget {
  const WithOfflineLine(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(networkProvider).value == Network.none;
    final member = ref.watch(sessionProvider.select((s) => s.member != null));
    final kept = ref.watch(
      downloadsProvider.select(
        (queue) => {
          for (final item in queue.items)
            if (item.isDone) item.work,
        }.length,
      ),
    );
    // Même forme avec ou sans la ligne : la page garde son état.
    return Column(
      children: [
        offline
            ? Material(
                color: const Color(0xFF5A2A0E),
                child: SafeArea(
                  bottom: false,
                  child: Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          const AppIcon('off', size: 19, color: _pale),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text(
                              'Hors ligne. ${switch (member ? kept : 0) {
                                0 => 'Les paroles restent disponibles.',
                                1 => 'Ton chant téléchargé reste disponible.',
                                final n => 'Tes $n chants téléchargés restent disponibles.',
                              }}',
                              style: body(13.5, 600, _pale),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : const SizedBox.shrink(),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: offline,
            child: child,
          ),
        ),
      ],
    );
  }

  static const _pale = Color(0xFFFFD9A8);
}
