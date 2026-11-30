import 'package:flutter/material.dart';

const background = Color(0xff171719);
const chrome = Color(0xff131315);
const surface = Color(0xff1b1b1e);
const raised = Color(0xff242428);
const border = Color(0xff323237);
const foreground = Color(0xffe0dfe2);
const muted = Color(0xffa1a1a1);
const accent = Color(0xffc7a36c);
const accentText = Color(0xff231d15);
const success = Color(0xff9bb4a4);
const terminalFont = 'Sky Terminal';
const controlTextStyle = TextStyle(
  fontFamily: terminalFont,
  fontSize: 16,
  fontWeight: FontWeight.normal,
);

ThemeData relinkTheme() {
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(5));
  final base = ThemeData(
    brightness: Brightness.dark,
    fontFamily: terminalFont,
    scaffoldBackgroundColor: background,
    colorScheme: const ColorScheme.dark(
      primary: accent,
      secondary: accent,
      secondaryContainer: raised,
      onSecondary: accentText,
      onSecondaryContainer: foreground,
      outlineVariant: border,
      onPrimary: accentText,
      surface: surface,
      onSurface: foreground,
      outline: border,
    ),
    splashFactory: NoSplash.splashFactory,
    visualDensity: VisualDensity.compact,
    dividerTheme: const DividerThemeData(color: border, space: 1, thickness: 1),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: foreground,
      displayColor: foreground,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: const BorderSide(color: border),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: raised,
      secondarySelectedColor: raised,
      labelStyle: controlTextStyle.copyWith(fontSize: 14, color: foreground),
      secondaryLabelStyle: controlTextStyle.copyWith(
        fontSize: 14,
        color: foreground,
      ),
      checkmarkColor: accent,
      side: const BorderSide(color: border),
      shape: shape,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 38),
        disabledBackgroundColor: raised,
        disabledForegroundColor: muted,
        textStyle: controlTextStyle,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: shape,
        minimumSize: const Size(0, 34),
        side: const BorderSide(color: border),
        foregroundColor: foreground,
        textStyle: controlTextStyle,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: background,
      hintStyle: const TextStyle(color: muted),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(5),
        borderSide: const BorderSide(color: border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(5),
        borderSide: const BorderSide(color: muted),
      ),
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel({required this.child, this.padding = EdgeInsets.zero, super.key});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
      side: const BorderSide(color: border),
    ),
    child: Padding(padding: padding, child: child),
  );
}

ThemeData mobileRelinkTheme() {
  final desktop = relinkTheme();
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
    side: const BorderSide(color: border),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: terminalFont,
    colorScheme: desktop.colorScheme,
    scaffoldBackgroundColor: background,
    dividerTheme: desktop.dividerTheme,
    appBarTheme: const AppBarTheme(
      backgroundColor: background,
      foregroundColor: foreground,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: shape,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: chrome,
      indicatorColor: raised,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => controlTextStyle.copyWith(
          color: states.contains(WidgetState.selected) ? accent : muted,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        textStyle: controlTextStyle.copyWith(fontSize: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        textStyle: controlTextStyle.copyWith(fontSize: 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
  );
}
