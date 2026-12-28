import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'features/player/lock_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final lockScreen = await startLockScreen();
  runApp(
    ProviderScope(
      // Les erreurs s'affichent avec un bouton « Réessayer » : pas de relance cachée.
      retry: (_, _) => null,
      overrides: [lockScreenProvider.overrideWithValue(lockScreen)],
      child: const App(),
    ),
  );
}
