import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/fetch.dart';
import '../../core/loading.dart';
import '../../core/memory.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/session.dart';
import '../downloads/download_widgets.dart';
import '../downloads/downloads.dart';
import 'models.dart';
import 'repository.dart';

/// Une page à montrer. `pdfPage` est vide pour une photo.
typedef _Sheet = ({File file, int? pdfPage, DateTime changed});

/// Les pages d'une partition : le fichier téléchargé, ou celui du serveur gardé
/// le temps de la lecture.
final _sheetsProvider = FutureProvider.autoDispose
    .family<List<_Sheet>, ({String work, String resource, Resource? preview})>((
      ref,
      id,
    ) async {
      final device = ref.watch(deviceProvider);
      if (!device.canStore) {
        throw const ApiException(
          'Ouvre les partitions depuis l’application Android.',
          status: 0,
        );
      }
      final api = ref.watch(apiProvider);
      final work = id.preview == null
          ? await ref.watch(workProvider(id.work).future)
          : null;
      final score =
          id.preview ??
          [
            for (final version in work!.versions)
              for (final resource in version.resources)
                if (resource.id == id.resource) resource,
          ].firstOrNull;
      if (score == null) {
        throw const ApiException(
          'Cette partition n’est plus disponible.',
          status: 404,
        );
      }
      final files =
          await ref.read(keptFilesProvider)(score.id) ??
          [for (final file in score.files) await _fetch(api, file)];
      return [
        for (final file in files)
          if (await _isPdf(file))
            for (var i = 0; i < await device.pdfPages(file.path); i++)
              (file: file, pdfPage: i, changed: await file.lastModified())
          else
            (file: file, pdfPage: null, changed: await file.lastModified()),
      ];
    });

Future<bool> _isPdf(File file) async {
  final start = await file.openRead(0, 1024).expand((bytes) => bytes).toList();
  return String.fromCharCodes(start).contains('%PDF-');
}

Future<(String, String)> _pictureKind(File file) async {
  final start = await file.openRead(0, 4).expand((bytes) => bytes).toList();
  return start.isNotEmpty && start.first == 0x89
      ? ('png', 'image/png')
      : ('jpg', 'image/jpeg');
}

Future<File> _fetch(ApiClient api, ResourceFile sheet) async {
  final file = viewedFile(sheet.sha256);
  if (await file.exists() && await file.length() == sheet.size) return file;
  final draft = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}');
  final response = await api.open(sheet.url, const {});
  if (response.statusCode != 200) {
    await response.stream.listen(null).cancel();
    throw ApiException(
      'Impossible d’ouvrir la partition. Réessaie.',
      status: response.statusCode,
    );
  }
  final output = draft.openWrite();
  try {
    await output.addStream(
      response.stream.timeout(const Duration(seconds: 30)),
    );
    await output.close();
    if (await draft.length() != sheet.size) throw ApiException.offline;
    return await draft.rename(file.path);
  } on http.ClientException {
    throw ApiException.offline;
  } on TimeoutException {
    throw ApiException.offline;
  } finally {
    if (await draft.exists()) await draft.delete();
  }
}

/// Une page dessinée, et sa hauteur pour une largeur de 1.
typedef _Picture = ({Uint8List bytes, double ratio});

/// Une page déjà dessinée reste prête : remonter ne la recharge pas.
final _pagesMemoryProvider = Provider((_) => RecentMemory(48 * 1024 * 1024));

/// `changed` distingue un fichier remplacé sous le même nom.
typedef _PageKey = ({String path, int? pdfPage, DateTime changed, int width});

_PageKey _pageKey(_Sheet sheet, MediaQueryData media) => (
  path: sheet.file.path,
  pdfPage: sheet.pdfPage,
  changed: sheet.changed,
  // Deux fois l'écran : la page reste nette quand on l'agrandit.
  width: (media.size.shortestSide * media.devicePixelRatio * 2).round().clamp(
    1000,
    2400,
  ),
);

final _pictureProvider = FutureProvider.autoDispose.family<_Picture, _PageKey>((
  ref,
  page,
) async {
  final kept = ref.keepAlive();
  final memory = ref.read(_pagesMemoryProvider);
  try {
    final picture = await _draw(ref.read(deviceProvider), page);
    memory.keep(picture.bytes.length, kept.close);
    return picture;
  } on Object {
    kept.close();
    rethrow;
  }
});

Future<_Picture> _draw(Device device, _PageKey page) async {
  final (:path, :pdfPage, changed: _, :width) = page;
  final bytes = pdfPage == null
      ? await File(path).readAsBytes()
      : await device.pdfPicture(path, pdfPage, width);
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final info = await ui.ImageDescriptor.encoded(buffer);
  final ratio = info.height / info.width;
  info.dispose();
  buffer.dispose();
  return (bytes: bytes, ratio: ratio);
}

/// Lecteur de partitions : les pages se suivent et défilent sous le doigt.
/// Deux doigts, ou deux touches rapides, agrandissent.
class ScorePage extends ConsumerStatefulWidget {
  const ScorePage(this.songId, this.resourceId, {super.key, this.preview});

  final String songId;
  final String resourceId;

  /// Une partition pas encore publiée : elle n'est pas dans la bibliothèque.
  final ({String title, Resource score})? preview;

  @override
  ConsumerState<ScorePage> createState() => _ScorePageState();
}

class _ScorePageState extends ConsumerState<ScorePage> {
  static const _gap = 10.0;
  static const _maxZoom = 4.0;

  final _down = ScrollController();
  final _across = ScrollController();

  /// Hauteur de chaque page dessinée. Les autres : une feuille A4.
  final _ratios = <int, double>{};
  final _fingers = <int, Offset>{};
  double _zoom = 1;
  int _page = 0;
  bool _saving = false;
  (List<_Sheet>, int)? _prepared;

  @override
  void dispose() {
    _down.dispose();
    _across.dispose();
    super.dispose();
  }

  double _height(int page, double width) =>
      width * (_ratios[page] ?? 1.414) + _gap;

  /// La page au milieu de l'écran.
  void _follow(int count, Size view) {
    // Le zoom du moment : l'écran n'est pas encore redessiné quand on agrandit.
    final width = view.width * _zoom;
    var left = _down.offset + _down.position.viewportDimension / 2;
    var page = 0;
    while (page < count - 1 && left > _height(page, width)) {
      left -= _height(page, width);
      page++;
    }
    if (page != _page) setState(() => _page = page);
  }

  /// Dessine d'avance les pages voisines, pour qu'elles arrivent sans attente.
  void _prepare(List<_Sheet> sheets) {
    final media = MediaQuery.of(context);
    for (final index in [_page + 1, _page + 2, _page + 3, _page - 1]) {
      if (index < 0 || index >= sheets.length) continue;
      ref
          .read(_pictureProvider(_pageKey(sheets[index], media)).future)
          .then<void>((_) {}, onError: (_) {}); // montrée si on y arrive
    }
  }

  /// Agrandit autour du point touché, qui reste sous le doigt.
  void _zoomTo(double zoom, Offset point, Size view) {
    zoom = zoom.clamp(1, _maxZoom);
    if (zoom == _zoom) return;
    final change = zoom / _zoom;
    final across = (_across.offset + point.dx) * change - point.dx;
    final down = (_down.offset + point.dy) * change - point.dy;
    setState(() => _zoom = zoom);
    _across.jumpTo(across.clamp(0, view.width * (zoom - 1)));
    _down.jumpTo(down < 0 ? 0 : down);
  }

  void _move(PointerMoveEvent event, Size view) {
    if (!_fingers.containsKey(event.pointer)) return;
    if (_fingers.length != 2) {
      _fingers[event.pointer] = event.localPosition;
      return;
    }
    double spread() {
      final [a, b] = _fingers.values.toList();
      return (a - b).distance;
    }

    final before = spread();
    _fingers[event.pointer] = event.localPosition;
    final after = spread();
    if (before < 1) return;
    final [a, b] = _fingers.values.toList();
    _zoomTo(_zoom * after / before, (a + b) / 2, view);
  }

  void _lift(PointerEvent event) {
    if (_fingers.length == 2) setState(() => _fingers.remove(event.pointer));
    _fingers.remove(event.pointer);
  }

  /// Le fichier sort de l'application : un compte est nécessaire, comme pour
  /// tout téléchargement.
  Future<void> _save(String title, Resource? score, List<_Sheet> sheets) async {
    if (ref.read(sessionProvider).member == null) {
      showMessage(context, 'Connecte-toi pour télécharger.');
      openPage(context, '/login');
      return;
    }
    setState(() => _saving = true);
    // Gardée aussi dans l'application, pour l'ouvrir sans Internet.
    String? refused;
    if (score != null && ref.read(downloadsProvider).of(score.id).isEmpty) {
      try {
        await ref.read(downloadsProvider.notifier).add(widget.songId, [score]);
      } on DownloadRefused catch (error) {
        refused = error.message;
      }
      if (!mounted) return;
    }
    final files = {for (final sheet in sheets) sheet.file.path: sheet};
    // Un nom de fichier n'accepte pas tous les signes.
    final name = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').trim();
    var message = 'Partition enregistrée dans tes Téléchargements.';
    try {
      final device = ref.read(deviceProvider);
      var number = 0;
      for (final MapEntry(key: path, value: sheet) in files.entries) {
        number++;
        final (extension, mime) = sheet.pdfPage != null
            ? ('pdf', 'application/pdf')
            : await _pictureKind(sheet.file);
        final page = files.length > 1 ? ' $number' : '';
        if (!await device.save(
          path,
          '$name - partition$page.$extension',
          mime,
        )) {
          message = 'Choisis où enregistrer la partition.';
        }
      }
    } on PlatformException {
      message = 'Impossible d’enregistrer la partition. Réessaie.';
    }
    if (!mounted) return;
    setState(() => _saving = false);
    showMessage(context, [message, ?refused].join(' '));
  }

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    final id = (
      work: widget.songId,
      resource: widget.resourceId,
      preview: preview?.score,
    );
    final sheets = ref.watch(_sheetsProvider(id));
    final work = preview != null
        ? null
        : ref.watch(workProvider(widget.songId)).value;
    final score = work?.versions
        .expand((version) => version.resources)
        .where((resource) => resource.id == widget.resourceId)
        .firstOrNull;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: BackHeader(
                preview?.title ?? work?.title ?? 'Partition',
                onBack: () => preview != null
                    ? Navigator.pop(context)
                    : goBack(context, '/song/${widget.songId}'),
              ),
            ),
            if (sheets.value case final value? when preview == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                child: _status(work?.title ?? 'Chant', score, value),
              ),
            Expanded(
              child: switch (sheets) {
                AsyncValue(:final value?) => LayoutBuilder(
                  builder: (_, box) => _reader(value, box.biggest),
                ),
                AsyncValue(isLoading: false, :final error?) =>
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: ErrorPanel(
                      error is ApiException
                          ? error.message
                          : 'Impossible d’afficher cette partition.',
                      onRetry: () => ref.invalidate(_sheetsProvider(id)),
                    ),
                  ),
                _ => const SoundLoader(),
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Dit clairement si la partition est téléchargée.
  Widget _status(String title, Resource? score, List<_Sheet> sheets) {
    final kept = watchKept(ref, {widget.resourceId}) == Kept.all;
    final asked = [...ref.watch(downloadsProvider).of(widget.resourceId)];
    final member = ref.watch(sessionProvider.select((s) => s.member != null));
    void save() => _save(title, score, sheets);
    if (kept) {
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
        decoration: BoxDecoration(
          color: AppColors.kept,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const AppIcon('check', size: 20, color: AppColors.ebony),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Téléchargée', style: body(15, 700, AppColors.ebony)),
            ),
            TextButton(
              onPressed: _saving ? null : save,
              child: Text(
                sheets.any((sheet) => sheet.pdfPage != null)
                    ? 'Enregistrer le PDF'
                    : 'Enregistrer',
                style: body(14, 700, AppColors.ebony),
              ),
            ),
          ],
        ),
      );
    }
    if (member && asked.isNotEmpty) {
      return TransferLine(
        Transfer(asked, ref.watch(downloadsProvider).blocked),
      );
    }
    return AppButton(
      'Télécharger la partition',
      icon: 'dl',
      busy: _saving,
      onPressed: save,
    );
  }

  Widget _reader(List<_Sheet> sheets, Size view) {
    if (_prepared != (sheets, _page)) {
      _prepared = (sheets, _page);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _prepare(sheets);
      });
    }
    final width = view.width * _zoom;
    // À deux doigts, on agrandit : la page ne défile pas en même temps.
    final physics = _fingers.length > 1
        ? const NeverScrollableScrollPhysics()
        : const ClampingScrollPhysics();
    return Stack(
      children: [
        Listener(
          onPointerDown: (event) {
            _fingers[event.pointer] = event.localPosition;
            if (_fingers.length == 2) setState(() {});
          },
          onPointerMove: (event) => _move(event, view),
          onPointerUp: _lift,
          onPointerCancel: _lift,
          child: GestureDetector(
            onDoubleTapDown: (tap) =>
                _zoomTo(_zoom > 1.05 ? 1 : 2, tap.localPosition, view),
            onDoubleTap: () {},
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (moved) {
                if (moved.metrics.axis == Axis.vertical) {
                  _follow(sheets.length, view);
                }
                return false;
              },
              child: Scrollbar(
                controller: _down,
                interactive: true,
                notificationPredicate: (moved) =>
                    moved.metrics.axis == Axis.vertical,
                child: SingleChildScrollView(
                  controller: _across,
                  scrollDirection: Axis.horizontal,
                  physics: physics,
                  child: SizedBox(
                    width: width,
                    height: view.height,
                    child: ListView.builder(
                      controller: _down,
                      physics: physics,
                      itemCount: sheets.length,
                      itemExtentBuilder: (index, _) =>
                          index < sheets.length ? _height(index, width) : null,
                      itemBuilder: (_, index) => Padding(
                        padding: const EdgeInsets.only(bottom: _gap),
                        child: _SheetView(
                          sheets[index],
                          index,
                          sharp: _zoom > 1.2,
                          onRatio: (ratio) {
                            if (_ratios[index] != ratio) {
                              setState(() => _ratios[index] = ratio);
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (sheets.length > 1)
          Positioned(
            left: 0,
            right: 0,
            bottom: 12,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.ebony.withValues(alpha: .8),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_page + 1} / ${sheets.length}',
                    semanticsLabel: 'Page ${_page + 1} sur ${sheets.length}',
                    style: body(13, 600),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SheetView extends ConsumerWidget {
  const _SheetView(
    this.sheet,
    this.index, {
    required this.sharp,
    required this.onRatio,
  });

  final _Sheet sheet;
  final int index;

  /// Agrandie : l'image entière. Sinon la largeur de l'écran suffit, et
  /// ménage la mémoire du téléphone.
  final bool sharp;
  final ValueChanged<double> onRatio;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = MediaQuery.of(context);
    final screen = (media.size.width * media.devicePixelRatio).round();
    final key = _pageKey(sheet, media);
    final width = key.width;
    final page = _pictureProvider(key);
    ref.listen(page, (_, now) {
      if (now.value case final picture?) onRatio(picture.ratio);
    });
    final picture = ref.watch(page);
    if (picture.hasError) {
      return const Center(child: Text('Impossible d’afficher cette page.'));
    }
    return ColoredBox(
      color: Colors.white,
      child: switch (picture.value) {
        final picture? => Image.memory(
          picture.bytes,
          fit: BoxFit.contain,
          cacheWidth: sharp || screen > width ? width : screen,
          gaplessPlayback: true,
          semanticLabel: 'Page ${index + 1} de la partition',
          errorBuilder: (_, _, _) =>
              const Center(child: Text('Impossible d’afficher cette page.')),
        ),
        null => const SoundLoader(),
      },
    );
  }
}
