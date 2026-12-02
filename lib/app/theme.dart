import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// "Soft Blue" tokens from the Figma Foundations page.
/// Hex values are eyeballed from a view-only screenshot; replace them with
/// the exact values once the Figma connector is signed in.
abstract final class CY {
  // Backgrounds
  static const bg = Color(0xFFCFEDE8);
  static const bgDeep = Color(0xFFB4E2DA);
  static const card = Color(0xFFFFFFFF);
  static const cardMuted = Color(0xFFEDEBF2);

  // Brand
  static const teal = Color(0xFF5CC6B4);
  static const tealDark = Color(0xFF3AA897);
  static const pink = Color(0xFFF7B6C9);
  static const pinkDark = Color(0xFFEA8FAB);
  static const red = Color(0xFFE5484D);

  // Text & lines
  static const ink = Color(0xFF221F2B);
  static const inkSoft = Color(0xFF4B4660);
  static const inkMuted = Color(0xFF8C879E);

  static const outline = 2.5;
  static const radius = 16.0;
  static const radiusPill = 999.0;
  static const shadowOffset = Offset(0, 4);

  static const border = BorderSide(color: ink, width: outline);
  static const hardShadow = [
    BoxShadow(color: ink, offset: shadowOffset, blurRadius: 0),
  ];
}

ThemeData buildTheme() {
  final body = GoogleFonts.nunitoTextTheme();
  final display = GoogleFonts.lilitaOne();

  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: CY.bg,
    colorScheme: ColorScheme.fromSeed(
      seedColor: CY.teal,
      primary: CY.teal,
      secondary: CY.pink,
      error: CY.red,
      surface: CY.card,
      onSurface: CY.ink,
    ),
    textTheme: body
        .copyWith(
          displayLarge: display.copyWith(fontSize: 56, color: CY.ink, height: 1),
          headlineMedium: display.copyWith(fontSize: 30, color: CY.ink),
          titleLarge: body.titleLarge?.copyWith(fontWeight: FontWeight.w900),
          bodyLarge: body.bodyLarge?.copyWith(fontWeight: FontWeight.w700),
          labelLarge: body.labelLarge?.copyWith(
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
          ),
        )
        .apply(bodyColor: CY.ink, displayColor: CY.ink),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: CY.card,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(CY.radius),
        borderSide: CY.border,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(CY.radius),
        borderSide: CY.border,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(CY.radius),
        borderSide: const BorderSide(color: CY.tealDark, width: 3),
      ),
    ),
  );
}

/// Handwritten accent ("caught mid-jump!", "← click!").
TextStyle scribble([double size = 22]) =>
    GoogleFonts.gochiHand(fontSize: size, color: CY.ink);
