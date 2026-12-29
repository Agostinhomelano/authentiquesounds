import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import 'models.dart';
import 'repository.dart';

/// Images des chants : gardées sur le téléphone après le premier affichage.
class CoverStore {
  const CoverStore(this._api, this._device);

  final ApiClient _api;
  final Device _device;

  /// L'adresse finit par l'empreinte de l'image : elle change avec elle.
  Future<File?> _file(String url) async {
    if (!_device.canStore) return null;
    final uri = Uri.parse(url);
    final work = uri.pathSegments.reversed.skip(2).first;
    final name = '${work}_${uri.queryParameters['v']}';
    if (!RegExp(r'^[\w-]+$').hasMatch(name)) return null;
    final folder = Directory('${(await _device.folder()).path}/covers');
    await folder.create(recursive: true);
    return File('${folder.path}/$name.jpg');
  }

  /// Erreur si l'image n'est pas encore là et que le serveur ne répond pas.
  Future<Uint8List> read(String url) async {
    final file = await _file(url);
    if (file != null && await file.exists()) return file.readAsBytes();
    final response = await _api.open(url, const {});
    final Uint8List bytes;
    try {
      bytes = await response.stream.toBytes().timeout(
        const Duration(seconds: 20),
      );
    } on http.ClientException {
      throw ApiException.offline;
    } on TimeoutException {
      throw ApiException.offline;
    }
    if (response.statusCode != 200) {
      throw ApiException('Image introuvable.', status: response.statusCode);
    }
    if (file != null) await _keep(file, bytes);
    return bytes;
  }

  static Future<void> _keep(File file, Uint8List bytes) async {
    try {
      // Renommé à la fin : une écriture coupée ne laisse pas d'image abîmée.
      final draft = File('${file.path}.${identityHashCode(bytes)}');
      await draft.writeAsBytes(bytes);
      await draft.rename(file.path);
      final work = file.uri.pathSegments.last.split('_').first;
      await for (final old in file.parent.list()) {
        final name = old.uri.pathSegments.last;
        if (name.startsWith('${work}_') && old.path != file.path) {
          await old.delete();
        }
      }
    } on FileSystemException {
      // Téléphone plein : l'image s'affiche quand même.
    }
  }

  /// Pour l'écran verrouillé, qui demande un fichier.
  Future<Uri?> fileOf(Work work) async {
    if (work.cover.isEmpty) return null;
    final file = await _file(work.cover);
    if (file == null) return null;
    if (!await file.exists()) await read(work.cover);
    return await file.exists() ? file.uri : null;
  }
}

final coverStoreProvider = Provider(
  (ref) => CoverStore(ref.watch(apiProvider), ref.watch(deviceProvider)),
);

final _coverProvider = FutureProvider.autoDispose.family<Uint8List, String>((
  ref,
  url,
) async {
  try {
    return await ref.watch(coverStoreProvider).read(url);
  } on Object {
    // Le serveur répond de nouveau : on réessaie.
    if (ref.mounted) {
      ref.listen(catalogueCheckedProvider, (_, _) => ref.invalidateSelf());
    }
    rethrow;
  }
});

/// L'image choisie ou la partition. Un chant qui n'a ni l'une ni l'autre garde
/// un dessin.
class SongCover extends ConsumerWidget {
  const SongCover(this.work, {super.key, this.size = 56, this.radius = 12});

  final Work work;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final drawing = Cover(work.id, size: size, radius: radius);
    if (work.cover.isEmpty) return drawing;
    final image = ref.watch(_coverProvider(work.cover));
    final bytes = image.value;
    if (bytes == null) {
      return image.hasError
          ? drawing
          : Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: AppColors.surfaceHigh,
                borderRadius: BorderRadius.circular(radius),
              ),
            );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => drawing,
      ),
    );
  }
}

/// Une photo du téléphone, déjà réduite pour ne pas user le forfait.
final picturePickerProvider = Provider<Future<Uint8List?> Function()>(
  (ref) => () async {
    final picture = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 85,
      requestFullMetadata: false,
    );
    return picture?.readAsBytes();
  },
);

void changeCover(BuildContext context, Work work) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.surface,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _CoverSheet(work),
);

class _CoverSheet extends ConsumerStatefulWidget {
  const _CoverSheet(this.work);

  final Work work;

  @override
  ConsumerState<_CoverSheet> createState() => _CoverSheetState();
}

class _CoverSheetState extends ConsumerState<_CoverSheet> with FormSending {
  void _send(Future<bool> Function(ApiClient api, String path) action) =>
      submit(() async {
        final path = 'works/${widget.work.id}/cover/edit/';
        if (!await action(ref.read(apiProvider), path)) return;
        try {
          await ref.read(catalogueProvider.notifier).refresh();
        } on ApiException {
          // L'image est changée. Elle s'affichera à la prochaine mise à jour.
        }
        if (!mounted) return;
        showMessage(context, 'L’image du chant est changée.');
        Navigator.pop(context);
      });

  void _choose() => _send((api, path) async {
    final Uint8List? bytes;
    try {
      bytes = await ref.read(picturePickerProvider)();
    } on Exception {
      throw const ApiException('Impossible d’ouvrir tes photos.', status: 0);
    }
    if (bytes == null) return false;
    await api.upload(path, bytes, 'image.jpg');
    return true;
  });

  void _reset() => _send((api, path) async {
    await api.delete(path);
    return true;
  });

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Image du chant', style: title(22)),
          const SizedBox(height: 4),
          Text(widget.work.title, style: body(14, 500, AppColors.textSoft)),
          const SizedBox(height: 16),
          if (error != null) ...[
            ErrorPanel(fieldError('file') ?? error!.message),
            const SizedBox(height: 14),
          ],
          AppButton('Choisir une photo', busy: busy, onPressed: _choose),
          const SizedBox(height: 10),
          AppButton(
            'Mettre la photo de la partition',
            icon: 'sheet',
            secondary: true,
            onPressed: busy ? null : _reset,
          ),
        ],
      ),
    ),
  );
}
