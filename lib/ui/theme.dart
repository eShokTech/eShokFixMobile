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

EShokThemePalette get eShokSelectedPalette {
  // The dark appearance deliberately keeps violet as its accent regardless
  // of which light color theme is selected.
  if (eShokThemePreference.value == 'dark') return eShokThemePalettes['purple']!;
  return eShokThemePalettes[eShokColorThemePreference.value] ?? eShokThemePalettes['purple']!;
}

final ValueNotifier<String> eShokThemePreference = ValueNotifier<String>('light');
final ValueNotifier<String> eShokColorThemePreference = ValueNotifier<String>('purple');

ThemeMode get eShokThemeMode => switch (eShokThemePreference.value) {
  'dark' => ThemeMode.dark,
  'system' => ThemeMode.system,
  _ => ThemeMode.light,
};

Color eShokBrandColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? eShokPurpleLight
        : eShokSelectedPalette.primary;

Color eShokGuidanceColor(BuildContext context) {
  if (Theme.of(context).brightness == Brightness.dark) return const Color(0xFF9B70E8);
  return switch (eShokColorThemePreference.value) {
    'guinda' => const Color(0xFF4B1428),
    'menta' => const Color(0xFF16835F),
    'cielo' => const Color(0xFF173F63),
    _ => eShokPurpleLight,
  };
}

ThemeData buildEShokFixTheme({String? colorTheme}) {
  final palette = eShokThemePalettes[colorTheme ?? eShokColorThemePreference.value] ??
      eShokThemePalettes['purple']!;
  final textPrimary = palette.ink;
  final textSecondary = Color.lerp(palette.ink, palette.canvas, .43)!;
  final surface = Color.lerp(Colors.white, palette.canvas, .38)!;
  final elevatedSurface = Color.lerp(Colors.white, palette.canvas, .62)!;
  final inputSurface = Color.lerp(Colors.white, palette.canvas, .82)!;
  final scheme = ColorScheme.fromSeed(
    seedColor: palette.primary,
    brightness: Brightness.light,
    surface: surface,
    primary: palette.primary,
    secondary: palette.primary,
    tertiary: palette.light,
    onSurface: textPrimary,
    onPrimary: Colors.white,
    onSecondary: Colors.white,
  ).copyWith(
    surfaceContainerLowest: Colors.white,
    surfaceContainerLow: elevatedSurface,
    surfaceContainer: surface,
    surfaceContainerHigh: inputSurface,
    surfaceContainerHighest: inputSurface,
    onSurfaceVariant: textSecondary,
    outline: palette.border,
    outlineVariant: palette.border,
  );
  final textTheme = Typography.material2021().black.apply(
    bodyColor: textPrimary,
    displayColor: textPrimary,
    fontFamily: 'Roboto',
  ).copyWith(
    bodySmall: TextStyle(color: textSecondary),
    labelSmall: TextStyle(color: textSecondary),
  );
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(18),
    side: BorderSide(color: palette.border),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    primaryColor: palette.primary,
    scaffoldBackgroundColor: palette.canvas,
    canvasColor: surface,
    cardColor: surface,
    fontFamily: 'Roboto',
    textTheme: textTheme,
    iconTheme: IconThemeData(color: textSecondary),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.canvas,
      foregroundColor: textPrimary,
      elevation: 0,
      centerTitle: false,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w800),
      iconTheme: IconThemeData(color: textPrimary),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: shape,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: elevatedSurface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
      contentTextStyle: TextStyle(color: textSecondary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: palette.border)),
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
      textStyle: TextStyle(color: textPrimary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: palette.border)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: textSecondary,
      textColor: textPrimary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: inputSurface,
      hintStyle: TextStyle(color: textSecondary),
      labelStyle: TextStyle(color: textSecondary),
      floatingLabelStyle: TextStyle(color: palette.primary, fontWeight: FontWeight.w700),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide(color: palette.primary, width: 1.7)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: elevatedSurface,
      indicatorColor: palette.light.withValues(alpha: .48),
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
      unselectedIconTheme: IconThemeData(color: textSecondary),
      selectedLabelTextStyle: TextStyle(color: palette.primary, fontWeight: FontWeight.w800),
      unselectedLabelTextStyle: TextStyle(color: textSecondary),
      indicatorColor: palette.light.withValues(alpha: .48),
      backgroundColor: elevatedSurface,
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
      backgroundColor: inputSurface,
      selectedColor: palette.light.withValues(alpha: .48),
      secondarySelectedColor: palette.light.withValues(alpha: .48),
      checkmarkColor: palette.primary,
      side: BorderSide(color: palette.border),
      labelStyle: TextStyle(color: textPrimary),
      secondaryLabelStyle: TextStyle(color: textPrimary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: palette.primary,
        foregroundColor: Colors.white,
        disabledBackgroundColor: Color.lerp(palette.canvas, palette.ink, .12),
        disabledForegroundColor: textSecondary,
        minimumSize: const Size(44, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.primary,
        disabledForegroundColor: textSecondary,
        side: BorderSide(color: palette.light),
        minimumSize: const Size(44, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: palette.primary, disabledForegroundColor: textSecondary),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: palette.primary),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.ink,
      contentTextStyle: const TextStyle(color: Colors.white),
      actionTextColor: palette.light,
      behavior: SnackBarBehavior.floating,
    ),
    dividerColor: palette.border,
    dividerTheme: DividerThemeData(color: palette.border, thickness: 1, space: 1),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.primary,
      selectionColor: palette.light.withValues(alpha: .35),
      selectionHandleColor: palette.primary,
    ),
  );
}

ThemeData buildEShokFixDarkTheme({String? colorTheme}) {
  // Dark mode is intentionally the one appearance that keeps the violet brand accent.
  const accent = eShokPurpleLight;
  const accentStrong = eShokPurple;
  const background = Color(0xFF111017);
  const appBarSurface = Color(0xFF1B1821);
  const surface = Color(0xFF211E29);
  const elevatedSurface = Color(0xFF292532);
  const inputSurface = Color(0xFF302C39);
  const border = Color(0xFF45404F);
  const textPrimary = Color(0xFFF5F2F8);
  const textSecondary = Color(0xFFBDB6C8);
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(18)),
    side: BorderSide(color: border),
  );
  final scheme = ColorScheme.fromSeed(
    seedColor: accentStrong,
    brightness: Brightness.dark,
    surface: surface,
    primary: accent,
    secondary: accent,
    tertiary: accentStrong,
    onSurface: textPrimary,
    onPrimary: const Color(0xFF21172E),
    onSecondary: const Color(0xFF21172E),
  ).copyWith(
    surfaceContainerLowest: background,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: elevatedSurface,
    surfaceContainerHighest: elevatedSurface,
    onSurfaceVariant: textSecondary,
    outline: border,
    outlineVariant: border,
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
    primaryColor: accent,
    scaffoldBackgroundColor: background,
    canvasColor: surface,
    cardColor: surface,
    fontFamily: 'Roboto',
    textTheme: textTheme,
    brightness: Brightness.dark,
    iconTheme: const IconThemeData(color: textSecondary),
    appBarTheme: const AppBarTheme(
      backgroundColor: appBarSurface,
      foregroundColor: textPrimary,
      elevation: 0,
      centerTitle: false,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w800),
      iconTheme: IconThemeData(color: textPrimary),
    ),
    cardTheme: const CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: shape,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: elevatedSurface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
      contentTextStyle: TextStyle(color: textSecondary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20)), side: BorderSide(color: border)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: elevatedSurface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: elevatedSurface,
      showDragHandle: true,
      dragHandleColor: textSecondary,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: elevatedSurface,
      surfaceTintColor: Colors.transparent,
      textStyle: TextStyle(color: textPrimary, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14)), side: BorderSide(color: border)),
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
      floatingLabelStyle: const TextStyle(color: accent, fontWeight: FontWeight.w700),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: border)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: border)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: accent, width: 1.7)),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: appBarSurface,
      indicatorColor: Color(0x556C4AB6),
      iconTheme: WidgetStatePropertyAll(IconThemeData(color: textSecondary)),
      labelTextStyle: WidgetStatePropertyAll(TextStyle(color: textSecondary, fontWeight: FontWeight.w600, fontSize: 11)),
    ).copyWith(
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
        color: states.contains(WidgetState.selected) ? accent : textSecondary,
      )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
        color: states.contains(WidgetState.selected) ? accent : textSecondary,
        fontWeight: states.contains(WidgetState.selected) ? FontWeight.w800 : FontWeight.w600,
        fontSize: 11,
      )),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: appBarSurface,
      selectedIconTheme: IconThemeData(color: accent),
      unselectedIconTheme: IconThemeData(color: textSecondary),
      selectedLabelTextStyle: TextStyle(color: accent, fontWeight: FontWeight.w800),
      unselectedLabelTextStyle: TextStyle(color: textSecondary),
      indicatorColor: Color(0x556C4AB6),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: accentStrong,
      foregroundColor: Colors.white,
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? accentStrong : null),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? accent : null),
      trackColor: WidgetStateProperty.resolveWith((states) =>
        states.contains(WidgetState.selected) ? accentStrong : null),
    ),
    radioTheme: const RadioThemeData(fillColor: WidgetStatePropertyAll(accent)),
    chipTheme: const ChipThemeData(
      backgroundColor: inputSurface,
      selectedColor: Color(0x556C4AB6),
      secondarySelectedColor: Color(0x556C4AB6),
      checkmarkColor: textPrimary,
      side: BorderSide(color: border),
      labelStyle: TextStyle(color: textPrimary),
      secondaryLabelStyle: TextStyle(color: textPrimary),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accentStrong,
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
        foregroundColor: accent,
        disabledForegroundColor: const Color(0xFFAAA3B4),
        side: const BorderSide(color: border),
        minimumSize: const Size(44, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: accent, disabledForegroundColor: const Color(0xFFAAA3B4)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: accent),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: elevatedSurface,
      contentTextStyle: TextStyle(color: textPrimary),
      actionTextColor: accent,
      behavior: SnackBarBehavior.floating,
    ),
    dividerColor: border,
    dividerTheme: const DividerThemeData(color: border, thickness: 1, space: 1),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: accent,
      selectionColor: Color(0x806C4AB6),
      selectionHandleColor: accent,
    ),
  );
}
