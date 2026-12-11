/// 通用小组件：状态徽标、分区卡片、空状态、表格拉伸、时间格式。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// HH:mm:ss
String formatHms(DateTime d) =>
    '${_pad2(d.hour)}:${_pad2(d.minute)}:${_pad2(d.second)}';

/// yyyy-MM-dd HH:mm:ss
String formatYmdHms(DateTime d) =>
    '${d.year}-${_pad2(d.month)}-${_pad2(d.day)} ${formatHms(d)}';

String _pad2(int v) => v.toString().padLeft(2, '0');

/// 网速展示：B/s · KB/s · MB/s · GB/s。
String formatRateBps(double bps) {
  final v = bps.isFinite && bps > 0 ? bps : 0.0;
  if (v < 1000) return '${v.toStringAsFixed(0)} B/s';
  if (v < 1000 * 1000) return '${(v / 1000).toStringAsFixed(1)} KB/s';
  if (v < 1000 * 1000 * 1000) return '${(v / (1000 * 1000)).toStringAsFixed(2)} MB/s';
  return '${(v / (1000 * 1000 * 1000)).toStringAsFixed(2)} GB/s';
}

/// 品牌 Logo 资源路径（与系统 AppIcon 同源）。
const String kAppLogoAsset = 'assets/brand/app_logo.png';

/// 统一品牌 Logo：侧栏、弹窗标题等处复用。
class AppLogo extends StatelessWidget {
  const AppLogo({
    super.key,
    this.size = 36,
    this.radius,
  });

  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final r = radius ?? AppTokens.radiusMd;
    return ClipRRect(
      borderRadius: BorderRadius.circular(r),
      child: Image.asset(
        kAppLogoAsset,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, error, stackTrace) => Container(
          width: size,
          height: size,
          color: Theme.of(context).colorScheme.primary,
          alignment: Alignment.center,
          child: Icon(
            Icons.router_outlined,
            size: size * 0.52,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

/// 表格操作列紧凑 IconButton 样式。
const compactIconButtonStyle = ButtonStyle(
  visualDensity: VisualDensity(horizontal: -4, vertical: -4),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  padding: WidgetStatePropertyAll(EdgeInsets.all(2)),
  minimumSize: WidgetStatePropertyAll(Size(24, 24)),
  maximumSize: WidgetStatePropertyAll(Size(24, 24)),
  fixedSize: WidgetStatePropertyAll(Size(24, 24)),
);

/// 弹性列宽度：父宽减去固定列预留，保证表格能横向拉满。
double flexColumnWidth(
  double available, {
  required double reserved,
  double min = 180,
  double max = 2000,
}) {
  if (!available.isFinite) return min;
  return (available - reserved).clamp(min, max);
}

/// 强制子组件至少占满可用宽度（用于 DataTable，避免右侧留白）。
class StretchWidth extends StatelessWidget {
  const StretchWidth({super.key, required this.builder});

  final Widget Function(BuildContext context, double availableWidth) builder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final avail = constraints.maxWidth.isFinite ? constraints.maxWidth : 0.0;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: avail),
            child: builder(context, avail),
          ),
        );
      },
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.dense = false,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 7 : 9, vertical: dense ? 2 : 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: color.withValues(alpha: isDark ? 0.45 : 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: dense ? 11 : 13, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: dense ? 11 : 12,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const [],
    this.padding = AppTokens.sectionPadding,
    this.accent = false,
    this.expand = false,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget> actions;
  final EdgeInsets padding;

  /// 左侧品牌色竖条，用于主操作卡片强调。
  final bool accent;

  /// 在父级提供高度约束时撑满剩余空间，并把 [child] 放进 Expanded。
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: accent ? Border(left: BorderSide(color: scheme.primary, width: 3)) : null,
        ),
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.1,
                          ),
                        ),
                        if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(subtitle!, style: TextStyle(fontSize: 12, color: muted, height: 1.35)),
                        ],
                      ],
                    ),
                  ),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: actions,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              if (expand) Expanded(child: child) else child,
            ],
          ),
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.hint, this.action});

  final IconData icon;
  final String title;
  final String? hint;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    // 父级高度不足时改为可滚动，避免 RenderFlex overflow。
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.maxHeight.isFinite;
        final content = Padding(
          padding: EdgeInsets.symmetric(vertical: bounded && constraints.maxHeight < 160 ? 8 : 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: bounded && constraints.maxHeight < 140 ? 40 : 52,
                height: bounded && constraints.maxHeight < 140 ? 40 : 52,
                decoration: BoxDecoration(
                  color: SemanticColors.surfaceMuted(context),
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: SemanticColors.border(context)),
                ),
                child: Icon(
                  icon,
                  size: bounded && constraints.maxHeight < 140 ? 20 : 24,
                  color: muted.withValues(alpha: 0.85),
                ),
              ),
              SizedBox(height: bounded && constraints.maxHeight < 160 ? 8 : 14),
              Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: muted)),
              if (hint != null) ...[
                const SizedBox(height: 6),
                Text(
                  hint!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: muted, height: 1.6),
                ),
              ],
              if (action != null) ...[
                SizedBox(height: bounded && constraints.maxHeight < 160 ? 10 : 16),
                action!,
              ],
            ],
          ),
        );
        if (!bounded) return content;
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(child: content),
          ),
        );
      },
    );
  }
}

/// 单色等宽文本块（命令与配置展示）。
class MonoBlock extends StatelessWidget {
  const MonoBlock(this.text, {super.key, this.maxHeight = 260});

  final String text;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0C0F13) : const Color(0xFFF5F6F8),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: SemanticColors.border(context)),
      ),
      child: SingleChildScrollView(
        child: SelectableText(
          text.trim().isEmpty ? '（空）' : text.trimRight(),
          style: TextStyle(
            fontFamily: 'Menlo',
            fontFamilyFallback: const ['Consolas', 'DejaVu Sans Mono', 'Courier New'],
            fontSize: 12,
            height: 1.55,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// 键值信息行，用于基本信息等只读展示。
class InfoRow extends StatelessWidget {
  const InfoRow({
    super.key,
    required this.label,
    required this.value,
    this.mono = false,
    this.copyable = false,
  });

  final String label;
  final String value;
  final bool mono;
  final bool copyable;

  bool get _canCopy {
    if (!copyable) return false;
    final v = value.trim();
    if (v.isEmpty) return false;
    if (v.startsWith('未能') || v.startsWith('连接后') || v == '—') return false;
    return true;
  }

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: value.trim()));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制$label')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: muted, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SelectableText(
                value,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  fontFamily: mono ? 'Menlo' : null,
                  fontFamilyFallback: mono ? const ['Consolas', 'Courier New'] : null,
                ),
              ),
            ),
            if (_canCopy)
              IconButton(
                tooltip: '复制',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: () => _copy(context),
                icon: const Icon(Icons.copy_outlined, size: 15),
              ),
          ],
        ),
      ],
    );
  }
}

