import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/loading.dart';
import '../../core/memory.dart';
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
      throw ApiException('Image indisponible.', status: response.statusCode);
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

final _coversMemoryProvider = Provider((_) => RecentMemory(16 * 1024 * 1024));

final _coverProvider = FutureProvider.autoDispose.family<Uint8List, String>((
  ref,
  url,
) async {
  final memory = ref.watch(_coversMemoryProvider);
  try {
    final bytes = await ref.watch(coverStoreProvider).read(url);
    // Déjà vue : elle reste prête quand la liste remonte.
    if (ref.mounted) memory.keep(bytes.length, ref.keepAlive().close);
    return bytes;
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
          : Pulse(
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(radius),
                ),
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
  /// La photo choisie, ou la partition. Rien n'est envoyé avant « Valider ».
  Uint8List? _photo;
  bool _score = false;

  void _pick({Uint8List? photo, bool score = false}) => setState(() {
    _photo = photo;
    _score = score;
  });

  Future<void> _choose() async {
    try {
      final photo = await ref.read(picturePickerProvider)();
      if (photo == null || !mounted) return;
      _pick(photo: photo);
    } on Exception {
      if (mounted) showMessage(context, 'Impossible d’accéder à tes photos.');
    }
  }

  void _save() => submit(() async {
    final api = ref.read(apiProvider);
    final path = 'works/${widget.work.id}/cover/edit/';
    if (_photo case final photo?) {
      await api.upload(path, photo, 'image.jpg');
    } else {
      await api.delete(path);
    }
    try {
      await ref.read(catalogueProvider.notifier).refresh();
    } on ApiException {
      // L'image est changée. Elle s'affichera à la prochaine mise à jour.
    }
    if (!mounted) return;
    showMessage(context, 'Image mise à jour.');
    Navigator.pop(context);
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
          if (_photo case final photo?) ...[
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.memory(
                  photo,
                  width: 160,
                  height: 160,
                  fit: BoxFit.cover,
                  semanticLabel: 'Photo choisie',
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          AppButton(
            _photo == null ? 'Choisir une photo' : 'Choisir une autre photo',
            secondary: true,
            onPressed: busy ? null : _choose,
          ),
          const SizedBox(height: 10),
          AppButton(
            'Utiliser la partition comme image',
            icon: _score ? 'check' : 'sheet',
            secondary: true,
            onPressed: busy ? null : () => _pick(score: !_score),
          ),
          const SizedBox(height: 18),
          AppButton(
            'Valider',
            busy: busy,
            onPressed: _photo == null && !_score ? null : _save,
          ),
        ],
      ),
    ),
  );
}
