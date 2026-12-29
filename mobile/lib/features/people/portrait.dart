import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../auth/login_page.dart';
import '../auth/session.dart';
import '../library/covers.dart';

/// Photos des membres. Jamais écrites sur le téléphone, et oubliées à la
/// déconnexion.
final _portraitProvider = FutureProvider.autoDispose.family<Uint8List?, String>(
  (ref, url) async {
    if (ref.watch(sessionProvider.select((s) => s.member?.id)) == null) {
      return null;
    }
    final response = await ref.watch(apiProvider).open(url, const {});
    if (response.statusCode != 200) return null;
    try {
      final bytes = await response.stream.toBytes().timeout(
        const Duration(seconds: 20),
      );
      if (ref.mounted) ref.keepAlive();
      return bytes;
    } on http.ClientException {
      throw ApiException.offline;
    } on TimeoutException {
      throw ApiException.offline;
    }
  },
);

/// La photo d'une personne, ou ses initiales.
class Portrait extends ConsumerWidget {
  const Portrait(this.name, this.url, {super.key, this.size = 48});

  final String name;
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = url == null ? null : ref.watch(_portraitProvider(url!)).value;
    final initials = Text(
      [
        for (final word in name.split(' ').take(2))
          if (word.isNotEmpty) word.characters.first.toUpperCase(),
      ].join(),
      textScaler: TextScaler.noScaling,
      style: body(size * .36, 700, AppColors.honey),
    );
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        clipBehavior: Clip.antiAlias,
        decoration: const BoxDecoration(
          color: AppColors.surfaceHigh,
          shape: BoxShape.circle,
        ),
        child: bytes == null
            ? initials
            : Image.memory(
                bytes,
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => initials,
              ),
      ),
    );
  }
}

void changePhoto(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.surface,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => const _PhotoSheet(),
);

class _PhotoSheet extends ConsumerStatefulWidget {
  const _PhotoSheet();

  @override
  ConsumerState<_PhotoSheet> createState() => _PhotoSheetState();
}

class _PhotoSheetState extends ConsumerState<_PhotoSheet> with FormSending {
  /// Rien n'est envoyé avant « Valider ».
  Uint8List? _photo;
  bool _remove = false;

  Future<void> _choose() async {
    try {
      final photo = await ref.read(picturePickerProvider)();
      if (photo == null || !mounted) return;
      setState(() {
        _photo = photo;
        _remove = false;
      });
    } on Exception {
      if (mounted) showMessage(context, 'Impossible d’accéder à tes photos.');
    }
  }

  void _save() => submit(() async {
    await ref.read(sessionProvider.notifier).changePhoto(_photo);
    if (!mounted) return;
    showMessage(context, _remove ? 'Photo retirée.' : 'Photo mise à jour.');
    Navigator.pop(context);
  });

  @override
  Widget build(BuildContext context) {
    final member = ref.watch(sessionProvider).member;
    if (member == null) return const SizedBox.shrink();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Ma photo', style: title(22)),
            const SizedBox(height: 4),
            Text(
              'Visible par les membres connectés.',
              style: body(14, 400, AppColors.textSoft),
            ),
            const SizedBox(height: 18),
            if (error != null) ...[
              ErrorPanel(fieldError('file') ?? error!.message),
              const SizedBox(height: 14),
            ],
            Center(
              child: _photo == null
                  ? Portrait(
                      member.fullName,
                      _remove ? null : member.photo,
                      size: 160,
                    )
                  : ClipOval(
                      child: Image.memory(
                        _photo!,
                        width: 160,
                        height: 160,
                        fit: BoxFit.cover,
                        semanticLabel: 'Photo choisie',
                      ),
                    ),
            ),
            const SizedBox(height: 18),
            AppButton(
              _photo == null ? 'Choisir une photo' : 'Choisir une autre photo',
              secondary: true,
              onPressed: busy ? null : _choose,
            ),
            if (member.photo != null && !_remove) ...[
              const SizedBox(height: 10),
              AppButton(
                'Retirer ma photo',
                icon: 'trash',
                secondary: true,
                onPressed: busy
                    ? null
                    : () => setState(() {
                        _photo = null;
                        _remove = true;
                      }),
              ),
            ],
            const SizedBox(height: 18),
            AppButton(
              'Valider',
              busy: busy,
              onPressed: _photo == null && !_remove ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}
