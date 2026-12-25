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

/// Light themes use their own brand color throughout the interface.
/// Dark mode intentionally retains the violet brand accent.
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
  const textPrimary = Color(0xFF282434);
  const textSecondary = Color(0xFF716B7A);
  final scheme = ColorScheme.fromSeed(
    seedColor: palette.primary,
    brightness: Brightness.light,
    surface: Colors.white,
    primary: palette.primary,
    secondary: palette.primary,
    tertiary: palette.light,
    onSurface: textPrimary,
    onPrimary: Colors.white,
    onSecondary: Colors.white,
  );
  final outline = palette.border;
  final inputFill = Color.lerp(Colors.white, palette.canvas, .72)!;
  final textTheme = Typography.material2021().black.apply(
    bodyColor: textPrimary,
    displayColor: textPrimary,
    fontFamily: 'Roboto',
  ).copyWith(
    bodySmall: const TextStyle(color: textSecondary),
    labelSmall: const TextStyle(color: textSecondary),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    primaryColor: palette.primary,
    scaffoldBackgroundColor: palette.canvas,
    canvasColor: palette.canvas,
    fontFamily: 'Roboto',
    textTheme: textTheme,
    iconTheme: const IconThemeData(color: textSecondary),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.canvas,
      foregroundColor: textPrimary,
      elevation: 0,
      centerTitle: false,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w800),
      iconTheme: const IconThemeData(color: textPrimary),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: outline),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
      contentTextStyle: const TextStyle(color: textSecondary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: Colors.white,
      showDragHandle: true,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      textStyle: const TextStyle(color: textPrimary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: outline)),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: textSecondary,
      textColor: textPrimary,
      contentPadding: EdgeInsets.symmetric(horizontal: 14),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: inputFill,
      hintStyle: const TextStyle(color: textSecondary),
      labelStyle: const TextStyle(color: textSecondary),
      floatingLabelStyle: TextStyle(color: palette.primary, fontWeight: FontWeight.w700),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: outline)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: outline)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.primary, width: 1.7)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: palette.light.withValues(alpha: .42),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
        color: states.contains(WidgetState.selected) ? palette.primary : textSecondary,
      )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
        color: states.contains(WidgetState.selected) ? palette.primary : textSecondary,
        fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
        fontSize: 11,
      )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      selectedIconTheme: IconThemeData(color: palette.primary),
      unselectedIconTheme: const IconThemeData(color: textSecondary),
      selectedLabelTextStyle: TextStyle(color: palette.primary, fontWeight: FontWeight.w800),
      unselectedLabelTextStyle: const TextStyle(color: textSecondary),
      indicatorColor: palette.light.withValues(alpha: .42),
      backgroundColor: Colors.white,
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
      backgroundColor: inputFill,
      selectedColor: palette.light.withValues(alpha: .42),
      secondarySelectedColor: palette.light.withValues(alpha: .42),
      checkmarkColor: palette.primary,
      side: BorderSide(color: outline),
      labelStyle: const TextStyle(color: textPrimary),
      secondaryLabelStyle: const TextStyle(color: textPrimary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: const Color(0xFFE5E1EA),
        disabledForegroundColor: const Color(0xFF77717F),
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.primary,
        disabledForegroundColor: const Color(0xFF8B8492),
        side: BorderSide(color: palette.light),
        minimumSize: const Size(44, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: palette.primary, disabledForegroundColor: const Color(0xFF8B8492)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: palette.primary),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF302B38),
      contentTextStyle: const TextStyle(color: Colors.white),
      actionTextColor: palette.light,
      behavior: SnackBarBehavior.floating,
    ),
    dividerColor: outline,
    dividerTheme: DividerThemeData(color: outline, thickness: 1, space: 1),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: palette.primary,
      selectionColor: palette.light.withValues(alpha: .35),
      selectionHandleColor: palette.primary,
    ),
  );
}

ThemeData buildEShokFixDarkTheme({String? colorTheme}) {
  final palette = eShokThemePalettes[colorTheme ?? eShokColorThemePreference.value] ??
      eShokThemePalettes['purple']!;
  // Neutral charcoal surfaces are lightly tinted by the selected palette.
  // This keeps each theme recognizable without flooding the interface.
  final background = Color.lerp(const Color(0xFF111017), palette.primary, .055)!;
  final appBarSurface = Color.lerp(const Color(0xFF1B1821), palette.primary, .075)!;
  final surface = Color.lerp(const Color(0xFF211E29), palette.primary, .085)!;
  final elevatedSurface = Color.lerp(const Color(0xFF292532), palette.primary, .10)!;
  final inputSurface = Color.lerp(const Color(0xFF302C39), palette.primary, .10)!;
  final border = Color.lerp(const Color(0xFF45404F), palette.primary, .12)!;
  const textPrimary = Color(0xFFF5F2F8);
  const textSecondary = Color(0xFFBDB6C8);
  final scheme = ColorScheme.fromSeed(
    seedColor: palette.primary,
    brightness: Brightness.dark,
    surface: surface,
    primary: eShokPurpleLight,
    secondary: palette.light,
    tertiary: palette.primary,
    onSurface: textPrimary,
    onPrimary: const Color(0xFF21172E),
    onSecondary: const Color(0xFF15121C),
  );
  final textTheme = Typography.material2021().white.apply(
    bodyColor: textPrimary,
    displayColor: textPrimary,
    fontFamily: 'Roboto',
  ).copyWith(
    bodySmall: const TextStyle(color: textSecondary),
    labelSmall: const TextStyle(color: textSecondary),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    primaryColor: eShokPurpleLight,
    scaffoldBackgroundColor: background,
    canvasColor: surface,
    cardColor: surface,
    fontFamily: 'Roboto',
    textTheme: textTheme,
    brightness: Brightness.dark,
    iconTheme: IconThemeData(color: palette.light),
    appBarTheme: AppBarTheme(
      backgroundColor: appBarSurface,
      foregroundColor: textPrimary,
      elevation: 0,
      centerTitle: false,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w800),
      iconTheme: const IconThemeData(color: textPrimary),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: elevatedSurface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
      contentTextStyle: const TextStyle(color: textSecondary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: border)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: elevatedSurface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: elevatedSurface,
      showDragHandle: true,
      dragHandleColor: textSecondary,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: elevatedSurface,
      surfaceTintColor: Colors.transparent,
      textStyle: const TextStyle(color: textPrimary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: border)),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: textSecondary,
      textColor: textPrimary,
      contentPadding: EdgeInsets.symmetric(horizontal: 14),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: inputSurface,
      hintStyle: const TextStyle(color: textSecondary),
      labelStyle: const TextStyle(color: textSecondary),
      floatingLabelStyle: const TextStyle(color: eShokPurpleLight, fontWeight: FontWeight.w700),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: eShokPurpleLight, width: 1.7)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: appBarSurface,
      indicatorColor: palette.primary.withValues(alpha: .32),
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
        color: states.contains(WidgetState.selected) ? eShokPurpleLight : textSecondary,
      )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
        color: states.contains(WidgetState.selected) ? eShokPurpleLight : textSecondary,
        fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
        fontSize: 11,
      )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: appBarSurface,
      selectedIconTheme: const IconThemeData(color: eShokPurpleLight),
      unselectedIconTheme: const IconThemeData(color: textSecondary),
      selectedLabelTextStyle: const TextStyle(color: eShokPurpleLight, fontWeight: FontWeight.w800),
      unselectedLabelTextStyle: const TextStyle(color: textSecondary),
      indicatorColor: palette.primary.withValues(alpha: .32),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: palette.primary,
      foregroundColor: Colors.white,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? palette.primary : null),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? eShokPurpleLight : null),
      trackColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? palette.primary : null),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.all(eShokPurpleLight)),
    chipTheme: ChipThemeData(
      backgroundColor: inputSurface,
      selectedColor: palette.primary.withValues(alpha: .30),
      secondarySelectedColor: palette.primary.withValues(alpha: .30),
      checkmarkColor: textPrimary,
      side: BorderSide(color: border),
      labelStyle: const TextStyle(color: textPrimary),
      secondaryLabelStyle: const TextStyle(color: textPrimary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: eShokPurple,
        foregroundColor: Colors.white,
        disabledBackgroundColor: const Color(0xFF403B49),
        disabledForegroundColor: const Color(0xFFB8B1C2),
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: eShokPurpleLight,
        disabledForegroundColor: const Color(0xFFAAA3B4),
        side: BorderSide(color: border),
        minimumSize: const Size(44, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: eShokPurpleLight, disabledForegroundColor: const Color(0xFFAAA3B4)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: eShokPurpleLight),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: elevatedSurface,
      contentTextStyle: const TextStyle(color: textPrimary),
      actionTextColor: palette.light,
      behavior: SnackBarBehavior.floating,
    ),
    dividerColor: border,
    dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: eShokPurpleLight,
      selectionColor: Color(0x806C4AB6),
      selectionHandleColor: eShokPurpleLight,
    ),
  );
}
