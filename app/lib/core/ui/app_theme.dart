import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_collection/core/ui/app_colors.dart';
import 'package:super_collection/core/ui/app_icon_sizes.dart';

abstract final class AppTheme {
  static ThemeData light() => _build(AppColors.light, Brightness.light);

  static ThemeData dark() => _build(AppColors.dark, Brightness.dark);

  static SystemUiOverlayStyle overlayFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: dark ? AppColors.dark.bg : AppColors.light.bg,
      systemNavigationBarIconBrightness:
          dark ? Brightness.light : Brightness.dark,
    );
  }

  static ThemeData _build(AppColors c, Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2F6FED),
      brightness: brightness,
    ).copyWith(
      primary: c.blue,
      surface: c.card,
      onSurface: c.text,
      onSurfaceVariant: c.muted,
      outline: c.line,
    );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.card,
      cardColor: c.card,
      dividerColor: c.line,
      extensions: [c],
      iconTheme: IconThemeData(size: AppIconSizes.theme, color: c.text),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          iconSize: AppIconSizes.theme,
          foregroundColor: c.text,
        ),
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: c.card,
        foregroundColor: c.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: overlayFor(brightness),
      ),
      dividerTheme: DividerThemeData(color: c.line, space: 1, thickness: 1),
      dialogTheme: DialogThemeData(backgroundColor: c.card),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: c.card),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.text,
        contentTextStyle: TextStyle(color: c.card),
      ),
    );
  }
}
