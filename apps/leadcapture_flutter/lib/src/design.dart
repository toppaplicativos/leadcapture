import 'package:flutter/material.dart';

const ink = Color(0xff171717);
const muted = Color(0xff686868);
const canvas = Color(0xfff5f5f5);
const line = Color(0xffe5e5e5);
const obsidian = Color(0xff0a0a0a);
const green = Color(0xff65dfa9);
const emerald = Color(0xff116a48);

ThemeData leadTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: ink,
    primary: ink,
    surface: Colors.white,
    brightness: Brightness.light,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    fontFamily: 'Inter',
    textTheme: const TextTheme(
      bodyMedium: TextStyle(fontSize: 14, height: 1.5, color: ink),
      titleMedium: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        backgroundColor: ink,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 52),
        foregroundColor: ink,
        side: const BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: ink, width: 1.7),
      ),
      labelStyle: const TextStyle(color: muted),
      hintStyle: const TextStyle(color: muted),
    ),
  );
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.dark = false, this.size = 31});
  final bool dark;
  final double size;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset(
        dark ? 'assets/brand-mark-dark.png' : 'assets/brand-mark.png',
        width: size,
        height: size,
        excludeFromSemantics: true,
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          'LeadCapture',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -.9,
            color: dark ? Colors.white : ink,
          ),
        ),
      ),
    ],
  );
}

class SectionWidth extends StatelessWidget {
  const SectionWidth({super.key, required this.child, this.vertical = 64});
  final Widget child;
  final double vertical;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: b.maxWidth < 600 ? 22 : 40,
            vertical: vertical,
          ),
          child: child,
        ),
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(
    this.title,
    this.description, {
    super.key,
    this.dark = false,
  });
  final String title, description;
  final bool dark;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: MediaQuery.sizeOf(context).width < 600
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start,
    children: [
      Text(
        title,
        textAlign: MediaQuery.sizeOf(context).width < 600
            ? TextAlign.center
            : TextAlign.start,
        style: TextStyle(
          fontSize: MediaQuery.sizeOf(context).width < 600 ? 32 : 42,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.6,
          height: 1.09,
          color: dark ? Colors.white : ink,
        ),
      ),
      const SizedBox(height: 14),
      Text(
        description,
        textAlign: MediaQuery.sizeOf(context).width < 600
            ? TextAlign.center
            : TextAlign.start,
        style: TextStyle(
          fontSize: 16,
          height: 1.55,
          color: dark ? const Color(0xffc2c8c4) : muted,
        ),
      ),
    ],
  );
}

class LightButton extends StatelessWidget {
  const LightButton(
    this.label,
    this.onPressed, {
    super.key,
    this.secondary = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool secondary;
  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: onPressed,
    iconAlignment: IconAlignment.end,
    icon: const Icon(Icons.arrow_forward_rounded, size: 18),
    label: Text(
      label,
      style: TextStyle(
        fontFamily: 'Inter',
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: secondary ? Colors.white : ink,
      ),
    ),
    style: FilledButton.styleFrom(
      backgroundColor: secondary ? const Color(0xff262927) : Colors.white,
      foregroundColor: secondary ? Colors.white : ink,
      minimumSize: const Size(0, 52),
      padding: const EdgeInsets.symmetric(horizontal: 16),
    ),
  );
}
