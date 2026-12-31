import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Vrai autour des pages quand le menu est sur le côté : tablette, ordinateur.
class WideScreen extends InheritedWidget {
  const WideScreen({super.key, required this.wide, required super.child});

  final bool wide;

  /// Un téléphone couché est large, mais trop bas pour cette disposition.
  static bool fits(Size size) =>
      size.width >= 700 &&
      (size.height >= 460 ||
          const {
            TargetPlatform.windows,
            TargetPlatform.macOS,
            TargetPlatform.linux,
          }.contains(defaultTargetPlatform));

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WideScreen>()?.wide ?? false;

  /// Assez de place pour mettre deux parties d'une page côte à côte.
  static bool roomy(BuildContext context) =>
      of(context) && MediaQuery.sizeOf(context).width >= 820;

  @override
  bool updateShouldNotify(WideScreen old) => old.wide != wide;
}

/// Une liste sur une, deux ou trois colonnes, selon la largeur disponible.
class Columns extends StatelessWidget {
  const Columns(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (!WideScreen.of(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final count = (box.maxWidth / 340).floor().clamp(1, 3);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var from = 0; from < children.length; from += count)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 24,
                children: [
                  for (var i = from; i < from + count; i++)
                    Expanded(
                      child: i < children.length
                          ? children[i]
                          : const SizedBox(),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Un bouton ou un champ qui ne s'étire pas sur toute la largeur d'un PC.
class Snug extends StatelessWidget {
  const Snug(this.child, {super.key, this.width = 340});

  final Widget child;
  final double width;

  @override
  // Toujours la même forme : un texte en cours de frappe survit au changement
  // de taille de la fenêtre.
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: SizedBox(
      width: WideScreen.of(context) ? width : double.infinity,
      child: child,
    ),
  );
}
