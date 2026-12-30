import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/device.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';

bool isPdf(PickedFile file) => file.name.toLowerCase().endsWith('.pdf');

/// Le plus lourd audio accepté, en octets.
const mostAudio = 50 * 1024 * 1024;

/// Laisse choisir un audio, ou les feuilles d'une partition. Refuse tout de
/// suite une feuille trop lourde : l'envoyer coûterait des données pour rien.
/// Un audio trop lourd peut encore être coupé.
Future<List<PickedFile>> pickContent(
  WidgetRef ref, {
  required bool audio,
}) async {
  final List<PickedFile> files;
  try {
    files = await ref
        .read(deviceProvider)
        .pick(
          audio
              ? const ['audio/*', 'video/*']
              : const ['application/pdf', 'image/jpeg', 'image/png'],
          many: !audio,
        );
  } on PlatformException {
    throw const ApiException('Impossible d’ouvrir ce fichier.', status: 400);
  }
  if (audio) return files;
  for (final file in files) {
    final most = isPdf(file) ? 20 : 10;
    if (file.size > most * 1024 * 1024) {
      throw ApiException('Fichier trop lourd : $most Mo maximum.', status: 400);
    }
  }
  return files;
}

/// Le contenu sert déjà ailleurs : c'est souvent une erreur de choix.
Future<bool> confirmSame(
  BuildContext context,
  ApiException found, {
  bool lyrics = false,
}) async {
  final matches = (found.data['matches'] as List? ?? const [])
      .cast<Map<String, dynamic>>();
  final same = matches.where((m) => m['resource'] != null).firstOrNull;
  final song = '« ${(same ?? matches.firstOrNull)?['title'] ?? ''} »';
  final (question, text, yes) = same == null
      ? (
          'Ce chant existe-t-il déjà ?',
          'Le chant $song lui ressemble.',
          'Publier quand même',
        )
      : (
          lyrics ? 'Sont-ce les bonnes paroles ?' : 'Est-ce le bon fichier ?',
          lyrics
              ? 'Elles sont déjà utilisées pour $song.'
              : 'Il est déjà utilisé pour $song.',
          'Utiliser quand même',
        );
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text(question, style: title(21)),
          content: Text(text, style: body(14.5, 400, AppColors.textSoft)),
          actions: [
            LinkButton('Annuler', () => Navigator.pop(context, false)),
            LinkButton(yes, () => Navigator.pop(context, true)),
          ],
        ),
      ) ??
      false;
}
