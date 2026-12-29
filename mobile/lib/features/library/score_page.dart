import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../downloads/downloads.dart';
import 'models.dart';
import 'repository.dart';

/// Une page à montrer. `pdfPage` est vide pour une photo.
typedef _Sheet = ({File file, int? pdfPage});

/// Les pages d'une partition : le fichier téléchargé, ou celui du serveur gardé
/// le temps de la lecture.
final _sheetsProvider = FutureProvider.autoDispose
    .family<List<_Sheet>, ({String work, String resource})>((ref, id) async {
      final device = ref.watch(deviceProvider);
      if (!device.canStore) {
        throw const ApiException(
          'Les partitions se lisent dans l’application Android.',
          status: 0,
        );
      }
      final api = ref.watch(apiProvider);
      final work = await ref.watch(workProvider(id.work).future);
      final score = [
        for (final version in work.versions)
          for (final resource in version.resources)
            if (resource.id == id.resource) resource,
      ].firstOrNull;
      if (score == null) {
        throw const ApiException(
          'Cette partition n’est plus publiée.',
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
              (file: file, pdfPage: i)
          else
            (file: file, pdfPage: null),
      ];
    });

Future<bool> _isPdf(File file) async {
  final start = await file.openRead(0, 1024).expand((bytes) => bytes).toList();
  return String.fromCharCodes(start).contains('%PDF-');
}

/// Dans le dossier que le téléphone vide tout seul quand il manque de place.
Future<File> _fetch(ApiClient api, ResourceFile sheet) async {
  final file = File('${Directory.systemTemp.path}/partition-${sheet.sha256}');
  if (await file.exists() && await file.length() == sheet.size) return file;
  final draft = File('${file.path}.${DateTime.now().microsecondsSinceEpoch}');
  final response = await api.open(sheet.url, const {});
  if (response.statusCode != 200) {
    await response.stream.listen(null).cancel();
    throw ApiException(
      'La partition n’a pas pu être ouverte.',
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

final _pictureProvider = FutureProvider.autoDispose
    .family<Uint8List, ({_Sheet sheet, int width})>((ref, page) {
      final (:file, :pdfPage) = page.sheet;
      return pdfPage == null
          ? file.readAsBytes()
          : ref.read(deviceProvider).pdfPicture(file.path, pdfPage, page.width);
    });

/// Lecteur de partitions : une page à la fois, qu'on agrandit avec deux doigts.
class ScorePage extends ConsumerStatefulWidget {
  const ScorePage(this.songId, this.resourceId, {super.key});

  final String songId;
  final String resourceId;

  @override
  ConsumerState<ScorePage> createState() => _ScorePageState();
}

class _ScorePageState extends ConsumerState<ScorePage> {
  final _pages = PageController();
  int _page = 0;
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _turn(int by) => _pages.animateToPage(
    _page + by,
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOut,
  );

  @override
  Widget build(BuildContext context) {
    final id = (work: widget.songId, resource: widget.resourceId);
    final sheets = ref.watch(_sheetsProvider(id));
    final work = ref.watch(workProvider(widget.songId)).value;
    final count = sheets.value?.length ?? 0;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: BackHeader(
                work?.title ?? 'Partition',
                onBack: () => goBack(context, '/song/${widget.songId}'),
              ),
            ),
            Expanded(
              child: switch (sheets) {
                AsyncValue(:final value?) => PageView.builder(
                  controller: _pages,
                  // Agrandie, la page se déplace sous le doigt sans tourner.
                  physics: _zoomed
                      ? const NeverScrollableScrollPhysics()
                      : const PageScrollPhysics(),
                  onPageChanged: (page) => setState(() {
                    _page = page;
                    _zoomed = false;
                  }),
                  itemCount: value.length,
                  itemBuilder: (_, index) => _SheetView(
                    value[index],
                    index,
                    (zoomed) => setState(() => _zoomed = zoomed),
                    key: ValueKey(index),
                  ),
                ),
                AsyncValue(isLoading: false, :final error?) =>
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: ErrorPanel(
                      error is ApiException
                          ? error.message
                          : 'Cette partition est illisible.',
                      onRetry: () => ref.invalidate(_sheetsProvider(id)),
                    ),
                  ),
                _ => const Center(child: CircularProgressIndicator()),
              },
            ),
            if (count > 1)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  RoundButton(
                    'left',
                    'Page précédente',
                    _page == 0 ? null : () => _turn(-1),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Text(
                      'Page ${_page + 1} sur $count',
                      style: body(14, 600),
                    ),
                  ),
                  RoundButton(
                    'right',
                    'Page suivante',
                    _page == count - 1 ? null : () => _turn(1),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _SheetView extends ConsumerStatefulWidget {
  const _SheetView(this.sheet, this.index, this.onZoom, {super.key});

  final _Sheet sheet;
  final int index;
  final ValueChanged<bool> onZoom;

  @override
  ConsumerState<_SheetView> createState() => _SheetViewState();
}

class _SheetViewState extends ConsumerState<_SheetView> {
  final _zoom = TransformationController();

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Deux fois l'écran : la page reste nette quand on l'agrandit.
    final width = (media.size.shortestSide * media.devicePixelRatio * 2)
        .round()
        .clamp(1000, 2400);
    final picture = ref.watch(
      _pictureProvider((sheet: widget.sheet, width: width)),
    );
    if (picture.hasError) {
      return const Center(child: Text('Cette page est illisible.'));
    }
    final bytes = picture.value;
    if (bytes == null) return const Center(child: CircularProgressIndicator());
    return InteractiveViewer(
      transformationController: _zoom,
      maxScale: 5,
      onInteractionEnd: (_) =>
          widget.onZoom(_zoom.value.getMaxScaleOnAxis() > 1.01),
      child: Center(
        child: Image.memory(
          bytes,
          cacheWidth: width,
          gaplessPlayback: true,
          semanticLabel: 'Page ${widget.index + 1} de la partition',
          errorBuilder: (_, _, _) => const Text('Cette page est illisible.'),
        ),
      ),
    );
  }
}
