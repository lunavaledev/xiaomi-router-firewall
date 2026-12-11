/// 应用主题与设计令牌。
///
/// 视觉方向：路由器运维控制台 —— 冷灰中性色 + 单一小米橙强调色，
/// 避免紫色渐变与卡片堆叠的通用 AI 风格。
library;

import 'package:material_ui/material_ui.dart';

/// 间距 / 圆角 / 布局常量（8pt 网格）。
class AppTokens {
  static const double space2 = 2;
  static const double space4 = 4;
  static const double space8 = 8;
  static const double space12 = 12;
  static const double space16 = 16;
  static const double space20 = 20;
  static const double space24 = 24;
  static const double space32 = 32;

  static const double radiusSm = 4;
  static const double radiusMd = 6;
  static const double radiusLg = 8;

  static const double sideNavWidth = 208;
  static const double bottomBarHeight = 40;

  /// 各内容页统一外边距。
  static const EdgeInsets pagePadding = EdgeInsets.fromLTRB(14, 8, 14, 12);

  /// SectionCard / 分区默认内边距。
  static const EdgeInsets sectionPadding = EdgeInsets.fromLTRB(14, 10, 14, 8);

  /// 品牌强调色（小米橙，饱和度克制）。
  static const Color brand = Color(0xFFFF6A00);
  static const Color brandPressed = Color(0xFFE85D00);

  static const Color lightBg = Color(0xFFF0F2F5);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceMuted = Color(0xFFF7F8FA);
  static const Color lightBorder = Color(0xFFE2E6EB);
  static const Color lightNav = Color(0xFFFAFBFC);

  static const Color darkBg = Color(0xFF0F1217);
  static const Color darkSurface = Color(0xFF171B22);
  static const Color darkSurfaceMuted = Color(0xFF12161C);
  static const Color darkBorder = Color(0xFF2A313C);
  static const Color darkNav = Color(0xFF14181F);
}

class AppTheme {
  static const seed = AppTokens.brand;

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.light,
      primary: AppTokens.brand,
      onPrimary: Colors.white,
      secondary: const Color(0xFF334155),
      surface: AppTokens.lightSurface,
    );
    return _base(scheme);
  }

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
      primary: const Color(0xFFFF7A1A),
      onPrimary: Colors.white,
      secondary: const Color(0xFF94A3B8),
      surface: AppTokens.darkSurface,
    );
    return _base(scheme);
  }

  static ThemeData _base(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;
    final border = isDark ? AppTokens.darkBorder : AppTokens.lightBorder;
    final bg = isDark ? AppTokens.darkBg : AppTokens.lightBg;
    final surface = isDark ? AppTokens.darkSurface : AppTokens.lightSurface;
    final mutedFill = isDark ? AppTokens.darkSurfaceMuted : AppTokens.lightSurfaceMuted;

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      visualDensity: VisualDensity.compact,
      splashFactory: InkSparkle.splashFactory,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          side: BorderSide(color: border),
        ),
      ),
      dividerTheme: DividerThemeData(color: border, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: surface,
        foregroundColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          color: scheme.onSurface,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        isDense: true,
        fillColor: mutedFill,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.onSurfaceVariant,
        ),
        hintStyle: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant.withValues(alpha: 0.75)),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          minimumSize: const Size(0, 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, letterSpacing: 0.1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(0, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          side: BorderSide(color: border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
      chipTheme: ChipThemeData(
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
        backgroundColor: mutedFill,
        // 避免 ColorScheme.fromSeed 派生的 secondaryContainer 偏紫。
        selectedColor: scheme.primary.withValues(alpha: isDark ? 0.22 : 0.12),
        checkmarkColor: scheme.primary,
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.primary.withValues(alpha: isDark ? 0.22 : 0.12);
          }
          return mutedFill;
        }),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          side: WidgetStatePropertyAll(BorderSide(color: border)),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return Colors.white;
            return scheme.onSurface;
          }),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return scheme.primary;
            return Colors.transparent;
          }),
          iconColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return Colors.white;
            return scheme.onSurfaceVariant;
          }),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.selected)) return Colors.white;
          return isDark ? const Color(0xFF9AA4B2) : const Color(0xFF64748B);
        }),
        trackColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.selected)) return scheme.primary;
          return isDark ? const Color(0xFF2A313C) : const Color(0xFFD6DBE2);
        }),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.radiusLg),
          side: BorderSide(color: border),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTokens.radiusSm)),
      ),
      dataTableTheme: DataTableThemeData(
        headingRowHeight: 28,
        dataRowMinHeight: 28,
        dataRowMaxHeight: 30,
        horizontalMargin: 8,
        columnSpacing: 18,
        headingTextStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  static ThemeData applyFallback(ThemeData t, bool isWindows) {
    return t.copyWith(
      textTheme: isWindows
          ? t.textTheme.apply(fontFamilyFallback: const ['Microsoft YaHei', 'Segoe UI', 'PingFang SC'])
          : t.textTheme.apply(fontFamilyFallback: const ['PingFang SC', 'Noto Sans CJK SC', 'Helvetica Neue']),
    );
  }
}

/// 统一的语义色（避免深色主题下硬编码色导致对比度不足）。
class SemanticColors {
  static Color danger(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFFFF7B72) : const Color(0xFFC92A2A);
  static Color warn(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFFE3B341) : const Color(0xFF9A6700);
  static Color ok(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? const Color(0xFF3FB950) : const Color(0xFF1A7F37);
  static Color info(BuildContext c) => Theme.of(c).colorScheme.primary;
  static Color muted(BuildContext c) => Theme.of(c).colorScheme.onSurfaceVariant;

  static Color border(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? AppTokens.darkBorder : AppTokens.lightBorder;

  static Color surfaceMuted(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? AppTokens.darkSurfaceMuted : AppTokens.lightSurfaceMuted;

  static Color nav(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? AppTokens.darkNav : AppTokens.lightNav;
}
