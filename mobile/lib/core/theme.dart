import 'package:material_ui/material_ui.dart';

/// Couleurs des maquettes : bois, cuivre et ambre sur fond d'ébène.
abstract final class AppColors {
  static const ebony = Color(0xFF17110E);
  static const surface = Color(0xFF241811);
  static const surfaceHigh = Color(0xFF33221A);
  static const line = Color(0xFF4A3327);
  static const brown = Color(0xFF472313);
  static const copper = Color(0xFF9C4817);
  static const amber = Color(0xFFF39A32);
  static const honey = Color(0xFFF5C27A);
  static const text = Color(0xFFFBF1E6);
  static const textSoft = Color(0xFFCDB6A3);
  static const textOnWood = Color(0xFFEBCDB0);

  /// Déjà sur le téléphone.
  static const kept = Color(0xFF9BD48A);
  static const error = Color(0xFFFF9C87);

  /// Les pastilles : quelque chose de nouveau.
  static const alert = Color(0xFFD9342B);
}

/// Texte courant. Figtree est une police variable : la graisse se règle sur son axe.
TextStyle body(double size, [int weight = 400, Color color = AppColors.text]) =>
    TextStyle(
      fontFamily: 'Figtree',
      fontSize: size,
      height: 1.35,
      color: color,
      fontWeight: FontWeight.values[weight ~/ 100 - 1],
      fontVariations: [FontVariation('wght', weight.toDouble())],
    );

/// Titres.
TextStyle title(double size, [Color color = AppColors.text]) =>
    TextStyle(fontFamily: 'Gloock', fontSize: size, height: 1.12, color: color);

ThemeData appTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.amber,
    onPrimary: AppColors.ebony,
    secondary: AppColors.honey,
    onSecondary: AppColors.ebony,
    surface: AppColors.ebony,
    onSurface: AppColors.text,
    error: AppColors.error,
    onError: AppColors.ebony,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.ebony,
    fontFamily: 'Figtree',
    textTheme: TextTheme(
      bodyLarge: body(16),
      bodyMedium: body(15),
      bodySmall: body(13, 400, AppColors.textSoft),
      titleMedium: body(16, 600),
      labelLarge: body(15, 700),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AppColors.surfaceHigh,
      contentTextStyle: body(14.5, 500),
      behavior: SnackBarBehavior.floating,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.amber,
    ),
  );
}
