/// 近 24 小时公网在线时间线（StatusPage 风格分格条）。
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// 有网 / 无网 / 未采样 三态时间线。
///
/// 用约 15 分钟一格的竖条代替整块色带，并画时钟刻度，避免「左边空白」
/// 被误读成掉线（未采样用斜线纹理，无网用实心警示色）。
class WanUptimeChart extends StatefulWidget {
  const WanUptimeChart({
    super.key,
    required this.series,
    this.times = const [],
    this.active = true,
    this.height = 44,
  });

  final List<bool?> series;
  final List<DateTime> times;
  final bool active;
  final double height;

  @override
  State<WanUptimeChart> createState() => _WanUptimeChartState();
}

class _WanUptimeChartState extends State<WanUptimeChart> {
  int? _hoverIndex;
  List<_Slot> _slots = const [];
  int _slotCount = 0;
  int _sourceLen = -1;
  bool? _sourceLast;
  DateTime? _sourceLastTime;
  DateTime _windowStart = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _windowEnd = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Widget build(BuildContext context) {
    final border = SemanticColors.border(context);
    final muted = SemanticColors.muted(context);
    final online = SemanticColors.ok(context);
    final offline = SemanticColors.danger(context).withValues(alpha: 0.85);
    final unknown = SemanticColors.surfaceMuted(context);
    final unknownStroke = muted.withValues(alpha: 0.35);

    if (widget.series.isEmpty) {
      return _emptyBox(border, muted, unknown);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            // 约 15 分钟一格；宽度不够时自动减少格数。
            // 对宽度取整再算格数，并做滞回，避免滚动条/布局微抖导致整图重映射。
            final rawCount = width.isFinite && width > 1
                ? math.min(96, math.max(48, (width.floor() / 8).floor()))
                : 96;
            final count = _stableSlotCount(rawCount);
            _ensureSlots(count);

            final hover = (_hoverIndex != null &&
                    _hoverIndex! >= 0 &&
                    _hoverIndex! < _slots.length)
                ? _slots[_hoverIndex!]
                : null;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 固定占位，悬停信息不插入文档流，避免整块图上下跳。
                SizedBox(
                  height: 40,
                  child: hover == null
                      ? const SizedBox.expand()
                      : _HoverBanner(slot: hover),
                ),
                const SizedBox(height: 8),
                Container(
                  height: widget.height,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    border: Border.all(color: border),
                    color: unknown,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: MouseRegion(
                    onExit: (_) {
                      if (_hoverIndex != null) {
                        setState(() => _hoverIndex = null);
                      }
                    },
                    onHover: (e) {
                      final w = e.localPosition.dx;
                      final total = math.max(1.0, width - 12);
                      if (_slots.isEmpty) return;
                      final idx =
                          (w / total * count).floor().clamp(0, count - 1);
                      if (idx != _hoverIndex) {
                        setState(() => _hoverIndex = idx);
                      }
                    },
                    child: CustomPaint(
                      painter: _SlotsPainter(
                        slots: _slots,
                        online: online,
                        offline: offline,
                        unknown: unknown,
                        unknownStroke: unknownStroke,
                        hoverIndex: _hoverIndex,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                _TimeAxis(
                  start: _windowStart,
                  end: _windowEnd,
                  color: muted,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        _Legend(online: online, offline: offline, unknownStroke: unknownStroke),
      ],
    );
  }

  Widget _emptyBox(Color border, Color muted, Color unknown) {
    return Container(
      height: widget.height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: border),
        color: unknown,
      ),
      child: Text('暂无采样', style: TextStyle(fontSize: 12, color: muted)),
    );
  }

  /// 格数滞回：宽度抖动一两格时保持旧值，避免整图跳格。
  int _stableSlotCount(int rawCount) {
    if (_slotCount <= 0) return rawCount;
    if ((rawCount - _slotCount).abs() <= 1) return _slotCount;
    return rawCount;
  }

  void _ensureSlots(int count) {
    final last = widget.series.isEmpty ? null : widget.series.last;
    final lastTime = widget.times.isEmpty ? null : widget.times.last;
    // 窗口右端对齐到「一格」边界，采样刷新时不再整体平移重映射。
    final alignedEnd = _alignedWindowEnd(DateTime.now(), count);
    final dataChanged = count != _slotCount ||
        widget.series.length != _sourceLen ||
        last != _sourceLast ||
        lastTime != _sourceLastTime;
    final windowMoved = alignedEnd != _windowEnd;
    if (!dataChanged && !windowMoved && _slots.length == count) return;

    _slotCount = count;
    _sourceLen = widget.series.length;
    _sourceLast = last;
    _sourceLastTime = lastTime;
    _windowEnd = alignedEnd;
    _windowStart = alignedEnd.subtract(const Duration(hours: 24));
    _slots = _buildSlots(
      series: widget.series,
      times: widget.times,
      slotCount: count,
      start: _windowStart,
      end: _windowEnd,
    );
  }

  /// 把「现在」对齐到 24h/格数 的整数倍，使格边界在两次对齐之间保持不变。
  static DateTime _alignedWindowEnd(DateTime now, int slotCount) {
    final n = math.max(1, slotCount);
    final slotMs =
        const Duration(hours: 24).inMilliseconds ~/ n;
    final ms = now.millisecondsSinceEpoch;
    final aligned = (ms ~/ slotMs) * slotMs;
    return DateTime.fromMillisecondsSinceEpoch(aligned);
  }

  static List<_Slot> _buildSlots({
    required List<bool?> series,
    required List<DateTime> times,
    required int slotCount,
    required DateTime start,
    required DateTime end,
  }) {
    final spanMs = end.difference(start).inMilliseconds;
    final slots = List<_Slot>.generate(slotCount, (i) {
      final t0 = start.add(Duration(milliseconds: spanMs * i ~/ slotCount));
      final t1 =
          start.add(Duration(milliseconds: spanMs * (i + 1) ~/ slotCount));
      return _Slot(start: t0, end: t1);
    });

    for (var i = 0; i < series.length; i++) {
      final t = i < times.length
          ? times[i]
          : end.subtract(Duration(seconds: 5 * (series.length - 1 - i)));
      var idx =
          ((t.difference(start).inMilliseconds) * slotCount / spanMs).floor();
      if (idx < 0) continue;
      if (idx >= slotCount) idx = slotCount - 1;
      slots[idx].add(series[i]);
    }
    return slots;
  }
}

class _Slot {
  _Slot({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
  bool? online;
  int sampleCount = 0;
  int onlineCount = 0;
  int offlineCount = 0;

  void add(bool? v) {
    if (v == null) return;
    sampleCount++;
    if (v) {
      onlineCount++;
      // 突出掉线：格内任一点无网 → 无网。
      online ??= true;
    } else {
      offlineCount++;
      online = false;
    }
  }

  String get statusLabel {
    if (sampleCount <= 0 || online == null) return '尚未采样';
    return online! ? '有网' : '无网';
  }
}

class _SlotsPainter extends CustomPainter {
  _SlotsPainter({
    required this.slots,
    required this.online,
    required this.offline,
    required this.unknown,
    required this.unknownStroke,
    required this.hoverIndex,
  });

  final List<_Slot> slots;
  final Color online;
  final Color offline;
  final Color unknown;
  final Color unknownStroke;
  final int? hoverIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (slots.isEmpty || size.width <= 0 || size.height <= 0) return;
    final n = slots.length;
    final gap = size.width / n > 6 ? 1.5 : 0.8;
    final slotW = (size.width - gap * (n - 1)) / n;
    final radius = Radius.circular(math.min(3, slotW / 2));
    final fill = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    for (var i = 0; i < n; i++) {
      final s = slots[i];
      final x = i * (slotW + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, 0, slotW, size.height),
        radius,
      );

      if (s.online == true) {
        fill.color = online;
        canvas.drawRRect(rect, fill);
      } else if (s.online == false) {
        fill.color = offline;
        canvas.drawRRect(rect, fill);
      } else {
        fill.color = unknown;
        canvas.drawRRect(rect, fill);
        // 斜线纹理 = 尚未采样，避免和「无网」混淆。
        stroke.color = unknownStroke;
        canvas.save();
        canvas.clipRRect(rect);
        for (var d = -size.height; d < slotW + size.height; d += 4) {
          canvas.drawLine(
            Offset(x + d, size.height),
            Offset(x + d + size.height, 0),
            stroke,
          );
        }
        canvas.restore();
      }

      if (hoverIndex == i) {
        stroke
          ..color = const Color(0x99000000)
          ..strokeWidth = 1.4;
        canvas.drawRRect(rect, stroke);
        stroke.strokeWidth = 1;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SlotsPainter oldDelegate) {
    return oldDelegate.slots != slots ||
        oldDelegate.hoverIndex != hoverIndex ||
        oldDelegate.online != online ||
        oldDelegate.offline != offline;
  }
}

class _HoverBanner extends StatelessWidget {
  const _HoverBanner({required this.slot});

  final _Slot slot;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final border = SemanticColors.border(context);
    final st = slot.statusLabel;
    final range =
        '${_hm(slot.start)} – ${_hm(slot.end)}';
    final detail = slot.sampleCount <= 0
        ? '此时间段还没有探测记录'
        : '探测 ${slot.sampleCount} 次'
            '${slot.offlineCount > 0 ? ' · 其中掉线 ${slot.offlineCount} 次' : ''}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: SemanticColors.surfaceMuted(context),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Text(
            st,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: slot.online == false
                  ? SemanticColors.danger(context)
                  : (slot.online == true
                      ? SemanticColors.ok(context)
                      : muted),
            ),
          ),
          const SizedBox(width: 10),
          Text(range, style: TextStyle(fontSize: 12, color: muted)),
          const Spacer(),
          Flexible(
            child: Text(
              detail,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        ],
      ),
    );
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _TimeAxis extends StatelessWidget {
  const _TimeAxis({
    required this.start,
    required this.end,
    required this.color,
  });

  final DateTime start;
  final DateTime end;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // 对齐整点，约每 6 小时一个刻度。
    final labels = <(double, String)>[];
    var t = DateTime(start.year, start.month, start.day, start.hour)
        .add(const Duration(hours: 1));
    while (t.isBefore(end)) {
      if (t.hour % 6 == 0) {
        final frac = t.difference(start).inMilliseconds /
            end.difference(start).inMilliseconds;
        if (frac > 0.04 && frac < 0.96) {
          labels.add((frac, _hm(t)));
        }
      }
      t = t.add(const Duration(hours: 1));
    }

    return SizedBox(
      height: 16,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text('24小时前', style: TextStyle(fontSize: 11, color: color)),
          ),
          for (final (frac, text) in labels)
            Align(
              alignment: Alignment(frac * 2 - 1, 0),
              child: Text(text, style: TextStyle(fontSize: 11, color: color)),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: Text('现在', style: TextStyle(fontSize: 11, color: color)),
          ),
        ],
      ),
    );
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:00';
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.online,
    required this.offline,
    required this.unknownStroke,
  });

  final Color online;
  final Color offline;
  final Color unknownStroke;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        _LegItem(color: online, label: '有网', muted: muted),
        _LegItem(color: offline, label: '无网', muted: muted),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(
              size: const Size(12, 12),
              painter: _HatchSwatchPainter(stroke: unknownStroke),
            ),
            const SizedBox(width: 6),
            Text('尚未采样', style: TextStyle(fontSize: 11.5, color: muted)),
          ],
        ),
      ],
    );
  }
}

class _LegItem extends StatelessWidget {
  const _LegItem({
    required this.color,
    required this.label,
    required this.muted,
  });

  final Color color;
  final String label;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 11.5, color: muted)),
      ],
    );
  }
}

class _HatchSwatchPainter extends CustomPainter {
  _HatchSwatchPainter({required this.stroke});

  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()
      ..style = PaintingStyle.fill
      ..color = const Color(0x14777777);
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = stroke;
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(2),
    );
    canvas.drawRRect(r, bg);
    canvas.save();
    canvas.clipRRect(r);
    for (var d = -size.height; d < size.width + size.height; d += 3.5) {
      canvas.drawLine(
        Offset(d, size.height),
        Offset(d + size.height, 0),
        border,
      );
    }
    canvas.restore();
    canvas.drawRRect(r, border);
  }

  @override
  bool shouldRepaint(covariant _HatchSwatchPainter oldDelegate) =>
      oldDelegate.stroke != stroke;
}
