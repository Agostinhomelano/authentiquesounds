import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';

// Les erreurs s'affichent avec un bouton « Réessayer » : pas de relance cachée.
void main() => runApp(ProviderScope(retry: (_, _) => null, child: const App()));
