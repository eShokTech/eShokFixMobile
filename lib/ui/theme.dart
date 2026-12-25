import 'package:material_ui/material_ui.dart';

const eShokPurple = Color(0xFF6C4AB6);
const eShokPurpleLight = Color(0xFFCBB9E8);
const eShokInk = Color(0xFF282234);
const eShokCanvas = Color(0xFFF8F7FB);
const eShokBorder = Color(0xFFE9E3F1);

class EShokThemePalette {
  const EShokThemePalette({
    required this.id,
    required this.name,
    required this.primary,
    required this.light,
    required this.ink,
    required this.canvas,
    required this.border,
  });

  final String id;
  final String name;
  final Color primary;
  final Color light;
  final Color ink;
  final Color canvas;
  final Color border;
}

const Map<String, EShokThemePalette> eShokThemePalettes = {
  'purple': EShokThemePalette(
    id: 'purple', name: 'Violeta',
    primary: Color(0xFF6C4AB6), light: Color(0xFFCBB9E8),
    ink: Color(0xFF282234), canvas: Color(0xFFF8F7FB), border: Color(0xFFE9E3F1),
  ),
  'guinda': EShokThemePalette(
    id: 'guinda', name: 'Guinda',
    primary: Color(0xFF7A243E), light: Color(0xFFD8AAB8),
    ink: Color(0xFF302129), canvas: Color(0xFFFAF5F7), border: Color(0xFFEBDDE2),
  ),
  'cielo': EShokThemePalette(
    id: 'cielo', name: 'Azul cielo',
    primary: Color(0xFF397FAE), light: Color(0xFFB8DDF2),
    ink: Color(0xFF202D38), canvas: Color(0xFFF4F9FC), border: Color(0xFFDCEAF2),
  ),
  'menta': EShokThemePalette(
    id: 'menta', name: 'Menta',
    primary: Color(0xFF278C70), light: Color(0xFFB5E2D2),
    ink: Color(0xFF20332E), canvas: Color(0xFFF4FAF7), border: Color(0xFFDCEDE5),
  ),
};

EShokThemePalette get eShokSelectedPalette =>
    eShokThemePalettes[eShokColorThemePreference.value] ?? eShokThemePalettes['purple']!;

/// Global appearance preferences shared by the app shell and Settings.
final ValueNotifier<String> eShokThemePreference = ValueNotifier<String>('light');
final ValueNotifier<String> eShokColorThemePreference = ValueNotifier<String>('purple');

ThemeMode get eShokThemeMode => switch (eShokThemePreference.value) {
  'dark' => ThemeMode.dark,
  'system' => ThemeMode.system,
  _ => ThemeMode.light,
};

ThemeData buildEShokFixTheme({String? colorTheme}) {
  final palette = eShokThemePalettes[colorTheme ?? eShokColorThemePreference.value] ??
      eShokThemePalettes['purple']!;
  final scheme = ColorScheme.fromSeed(
    seedColor: palette.primary,
    brightness: Brightness.light,
    surface: Colors.white,
    primary: palette.primary,
    secondary: palette.light,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    primaryColor: palette.primary,
    scaffoldBackgroundColor: palette.canvas,
    fontFamily: 'Roboto',
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.white,
      foregroundColor: palette.ink,
      elevation: 0,
      centerTitle: false,
      surfaceTintColor: Colors.white,
      titleTextStyle: TextStyle(color: palette.ink, fontSize: 20, fontWeight: FontWeight.w800),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: palette.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: palette.canvas,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.primary, width: 1.6)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: palette.light.withValues(alpha: .42),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
        color: states.contains(WidgetState.selected) ? palette.primary : const Color(0xFF847B91),
        fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
        fontSize: 11,
      )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      selectedIconTheme: IconThemeData(color: palette.primary),
      selectedLabelTextStyle: TextStyle(color: palette.primary, fontWeight: FontWeight.w800),
      indicatorColor: palette.light.withValues(alpha: .42),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: palette.primary,
      foregroundColor: Colors.white,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? palette.primary : null),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? palette.primary : null),
      trackColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? palette.light : null),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.all(palette.primary)),
    chipTheme: ChipThemeData(
      selectedColor: palette.light.withValues(alpha: .42),
      secondarySelectedColor: palette.light.withValues(alpha: .42),
      checkmarkColor: palette.primary,
      side: BorderSide(color: palette.border),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.primary,
        foregroundColor: Colors.white,
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.primary,
        side: BorderSide(color: palette.light),
        minimumSize: const Size(44, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    dividerColor: palette.border,
  );
}

ThemeData buildEShokFixDarkTheme({String? colorTheme}) {
  final palette = eShokThemePalettes[colorTheme ?? eShokColorThemePreference.value] ??
      eShokThemePalettes['purple']!;
  const background = Color(0xFF15121C);
  const surface = Color(0xFF211C2B);
  const border = Color(0xFF393044);
  final scheme = ColorScheme.fromSeed(
    seedColor: palette.primary,
    brightness: Brightness.dark,
    surface: surface,
    primary: palette.light,
    secondary: palette.primary,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    primaryColor: palette.light,
    scaffoldBackgroundColor: background,
    fontFamily: 'Roboto',
    appBarTheme: const AppBarTheme(
      backgroundColor: surface,
      foregroundColor: Color(0xFFF5F1FA),
      elevation: 0,
      centerTitle: false,
      surfaceTintColor: surface,
      titleTextStyle: TextStyle(color: Color(0xFFF5F1FA), fontSize: 20, fontWeight: FontWeight.w800),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF292333),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.light, width: 1.6)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: palette.primary.withValues(alpha: .35),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
        color: states.contains(WidgetState.selected) ? palette.light : const Color(0xFFAAA1B8),
        fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
        fontSize: 11,
      )),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: palette.primary,
      foregroundColor: Colors.white,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.primary,
        foregroundColor: Colors.white,
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.light,
        side: const BorderSide(color: border),
        minimumSize: const Size(44, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    dividerColor: border,
  );
}
