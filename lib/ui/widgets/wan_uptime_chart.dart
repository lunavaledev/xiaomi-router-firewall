/// 近 24 小时公网网速曲线：下行 / 上行双线，连通状态用背景色带标注。
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../services/wan_uptime_history.dart';
import '../theme.dart';
import 'common.dart';

/// 下行 / 上行各一条峰值曲线；绿 / 红斜纹 / 灰斜纹表示有网 / 断网 / 未记录。
///
/// 未采样区域不连线，避免把空窗误读成 0 速；旧采样无速率时画在底部。
class WanUptimeChart extends StatefulWidget {
  const WanUptimeChart({
    super.key,
    required this.samples,
    this.window = const Duration(hours: 24),
    this.active = true,
    this.height = 148,
  });

  final List<WanUptimeSample> samples;

  /// 横轴时间窗，最长 24 小时。
  final Duration window;
  final bool active;
  final double height;

  Duration get clampedWindow {
    if (window <= Duration.zero) return const Duration(hours: 24);
    if (window > const Duration(hours: 24)) return const Duration(hours: 24);
    return window;
  }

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
  double? _sourceLastRx;
  double? _sourceLastTx;
  double _maxSpeed = 0;
  Duration _sourceWindow = Duration.zero;
  DateTime _windowStart = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _windowEnd = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  Widget build(BuildContext context) {
    final border = SemanticColors.border(context);
    final muted = SemanticColors.muted(context);
    final online = SemanticColors.ok(context);
    final offline = SemanticColors.danger(context);
    // 未记录用冷灰，和绿色有网、红色断网区分开。
    final unknown = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8B949E)
        : const Color(0xFF6E7781);
    // 下行偏品牌橙，上行偏蓝，两条线一眼可分。
    final down = Theme.of(context).colorScheme.primary;
    final up = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF58A6FF)
        : const Color(0xFF0969DA);
    final plotBg = Theme.of(context).colorScheme.surface;

    if (widget.samples.isEmpty) {
      return _emptyBox(border, muted, SemanticColors.surfaceMuted(context));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            // 点密度约等于柱图时代的格数；宽度抖动时滞回，避免整图重映射。
            final rawCount = width.isFinite && width > 1
                ? math.min(120, math.max(60, (width.floor() / 6).floor()))
                : 96;
            final count = _stableSlotCount(rawCount);
            _ensureSlots(count);

            final hover =
                (_hoverIndex != null &&
                    _hoverIndex! >= 0 &&
                    _hoverIndex! < _slots.length)
                ? _slots[_hoverIndex!]
                : null;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox(
                      width: 76,
                      height: widget.height,
                      child: _SpeedAxis(maxSpeed: _maxSpeed, color: muted),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Container(
                        height: widget.height,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusSm,
                          ),
                          border: Border.all(color: border),
                          color: plotBg,
                        ),
                        padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
                        child: LayoutBuilder(
                          builder: (context, inner) {
                            final plotW = inner.maxWidth;
                            return MouseRegion(
                              onExit: (_) {
                                if (_hoverIndex != null) {
                                  setState(() => _hoverIndex = null);
                                }
                              },
                              onHover: (e) {
                                final w = e.localPosition.dx;
                                final total = math.max(1.0, plotW);
                                if (_slots.isEmpty) return;
                                final idx = (w / total * count).floor().clamp(
                                  0,
                                  count - 1,
                                );
                                if (idx != _hoverIndex) {
                                  setState(() => _hoverIndex = idx);
                                }
                              },
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  CustomPaint(
                                    painter: _LinePainter(
                                      slots: _slots,
                                      maxSpeed: _maxSpeed,
                                      online: online,
                                      offline: offline,
                                      unknown: unknown,
                                      down: down,
                                      up: up,
                                      grid: muted.withValues(alpha: 0.18),
                                      hoverIndex: _hoverIndex,
                                    ),
                                    child: const SizedBox.expand(),
                                  ),
                                  if (hover != null && _hoverIndex != null)
                                    _HoverTip(
                                      slot: hover,
                                      index: _hoverIndex!,
                                      slotCount: count,
                                      plotWidth: plotW,
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(left: 82),
                  child: _TimeAxis(
                    start: _windowStart,
                    end: _windowEnd,
                    window: widget.clampedWindow,
                    color: muted,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 10),
        _Legend(
          online: online,
          offline: offline,
          unknown: unknown,
          down: down,
          up: up,
        ),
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

  int _stableSlotCount(int rawCount) {
    if (_slotCount <= 0) return rawCount;
    if ((rawCount - _slotCount).abs() <= 1) return _slotCount;
    return rawCount;
  }

  void _ensureSlots(int count) {
    final last = widget.samples.isEmpty ? null : widget.samples.last;
    final lastTime = last?.at;
    final win = widget.clampedWindow;
    final alignedEnd = _alignedWindowEnd(DateTime.now(), count, win);
    final dataChanged =
        count != _slotCount ||
        widget.samples.length != _sourceLen ||
        last?.online != _sourceLast ||
        lastTime != _sourceLastTime ||
        last?.rxBps != _sourceLastRx ||
        last?.txBps != _sourceLastTx ||
        win != _sourceWindow;
    final windowMoved = alignedEnd != _windowEnd;
    if (!dataChanged && !windowMoved && _slots.length == count) return;

    _slotCount = count;
    _sourceLen = widget.samples.length;
    _sourceLast = last?.online;
    _sourceLastTime = lastTime;
    _sourceLastRx = last?.rxBps;
    _sourceLastTx = last?.txBps;
    _sourceWindow = win;
    _windowEnd = alignedEnd;
    _windowStart = alignedEnd.subtract(win);
    _slots = _buildSlots(
      samples: widget.samples,
      slotCount: count,
      start: _windowStart,
      end: _windowEnd,
    );
    var peak = 0.0;
    for (final s in _slots) {
      if (s.peakRx > peak) peak = s.peakRx;
      if (s.peakTx > peak) peak = s.peakTx;
    }
    _maxSpeed = peak;
  }

  static DateTime _alignedWindowEnd(
    DateTime now,
    int slotCount,
    Duration window,
  ) {
    final n = math.max(1, slotCount);
    final slotMs = math.max(1, window.inMilliseconds ~/ n);
    final ms = now.millisecondsSinceEpoch;
    final aligned = (ms ~/ slotMs) * slotMs;
    return DateTime.fromMillisecondsSinceEpoch(aligned);
  }

  static List<_Slot> _buildSlots({
    required List<WanUptimeSample> samples,
    required int slotCount,
    required DateTime start,
    required DateTime end,
  }) {
    final spanMs = end.difference(start).inMilliseconds;
    final slots = List<_Slot>.generate(slotCount, (i) {
      final t0 = start.add(Duration(milliseconds: spanMs * i ~/ slotCount));
      final t1 = start.add(
        Duration(milliseconds: spanMs * (i + 1) ~/ slotCount),
      );
      return _Slot(start: t0, end: t1);
    });

    for (final sample in samples) {
      final t = sample.at;
      var idx = ((t.difference(start).inMilliseconds) * slotCount / spanMs)
          .floor();
      if (idx < 0) continue;
      if (idx >= slotCount) idx = slotCount - 1;
      slots[idx].add(sample);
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
  bool hasSpeed = false;
  double peakRx = 0;
  double peakTx = 0;
  double peakTotal = 0;
  double sumRx = 0;
  double sumTx = 0;
  int speedCount = 0;

  void add(WanUptimeSample sample) {
    sampleCount++;
    if (sample.online) {
      onlineCount++;
      online ??= true;
    } else {
      offlineCount++;
      online = false;
    }
    if (!sample.hasSpeed) return;
    hasSpeed = true;
    speedCount++;
    final rx = sample.rxBps ?? 0;
    final tx = sample.txBps ?? 0;
    if (rx > peakRx) peakRx = rx;
    if (tx > peakTx) peakTx = tx;
    final total = rx + tx;
    if (total > peakTotal) peakTotal = total;
    sumRx += rx;
    sumTx += tx;
  }

  double get avgRx => speedCount <= 0 ? 0 : sumRx / speedCount;
  double get avgTx => speedCount <= 0 ? 0 : sumTx / speedCount;

  /// 曲线用值：有速率用峰值；旧采样无速率则视为 0，仍靠色带表达连通。
  double? get plotRx {
    if (sampleCount <= 0) return null;
    return hasSpeed ? peakRx : 0;
  }

  double? get plotTx {
    if (sampleCount <= 0) return null;
    return hasSpeed ? peakTx : 0;
  }

  String get statusLabel {
    if (sampleCount <= 0 || online == null) return '未记录';
    return online! ? '有网' : '断网';
  }
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.slots,
    required this.maxSpeed,
    required this.online,
    required this.offline,
    required this.unknown,
    required this.down,
    required this.up,
    required this.grid,
    required this.hoverIndex,
  });

  final List<_Slot> slots;
  final double maxSpeed;
  final Color online;
  final Color offline;
  final Color unknown;
  final Color down;
  final Color up;
  final Color grid;
  final int? hoverIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (slots.isEmpty || size.width <= 0 || size.height <= 0) return;

    final n = slots.length;
    final slotW = size.width / n;

    _paintStatusBands(canvas, size, slotW);
    _paintGrid(canvas, size);
    // 先画下行再画上行，重叠时上行更醒目。
    _paintSeries(canvas, size, slotW, down, (s) => s.plotRx, fill: true);
    _paintSeries(canvas, size, slotW, up, (s) => s.plotTx, fill: false);
    _paintHover(canvas, size, slotW);
  }

  void _paintGrid(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = grid;
    canvas.drawLine(
      Offset(0, size.height * 0.5),
      Offset(size.width, size.height * 0.5),
      gridPaint,
    );
    canvas.drawLine(Offset(0, 0.5), Offset(size.width, 0.5), gridPaint);
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      gridPaint,
    );
  }

  /// 有网绿带 / 断网红斜纹 / 未记录灰斜纹，三态一眼可辨。
  void _paintStatusBands(Canvas canvas, Size size, double slotW) {
    var i = 0;
    while (i < slots.length) {
      final state = _stateOf(slots[i]);
      final start = i;
      while (i < slots.length && _stateOf(slots[i]) == state) {
        i++;
      }
      final rect = Rect.fromLTRB(start * slotW, 0, i * slotW, size.height);
      switch (state) {
        case _SlotState.online:
          canvas.drawRect(
            rect,
            Paint()
              ..style = PaintingStyle.fill
              ..color = online.withValues(alpha: 0.10),
          );
        case _SlotState.offline:
          _paintStripedBand(
            canvas,
            rect,
            fill: offline.withValues(alpha: 0.22),
            stripe: offline.withValues(alpha: 0.55),
            edge: offline.withValues(alpha: 0.9),
          );
        case _SlotState.unknown:
          _paintStripedBand(
            canvas,
            rect,
            fill: unknown.withValues(alpha: 0.10),
            stripe: unknown.withValues(alpha: 0.40),
            edge: unknown.withValues(alpha: 0.55),
            stripeGap: 5,
          );
      }
    }
  }

  void _paintStripedBand(
    Canvas canvas,
    Rect rect, {
    required Color fill,
    required Color stripe,
    required Color edge,
    double stripeGap = 7,
  }) {
    canvas.drawRect(
      rect,
      Paint()
        ..style = PaintingStyle.fill
        ..color = fill,
    );
    final stripePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = stripe;
    canvas.save();
    canvas.clipRect(rect);
    for (var d = -rect.height; d < rect.width + rect.height; d += stripeGap) {
      canvas.drawLine(
        Offset(rect.left + d, rect.bottom),
        Offset(rect.left + d + rect.height, rect.top),
        stripePaint,
      );
    }
    canvas.restore();
    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = edge;
    canvas.drawLine(
      Offset(rect.left, rect.top),
      Offset(rect.left, rect.bottom),
      edgePaint,
    );
    canvas.drawLine(
      Offset(rect.right, rect.top),
      Offset(rect.right, rect.bottom),
      edgePaint,
    );
  }

  void _paintSeries(
    Canvas canvas,
    Size size,
    double slotW,
    Color color,
    double? Function(_Slot) valueOf, {
    required bool fill,
  }) {
    var segment = <Offset>[];

    void flush() {
      if (segment.length < 2) {
        if (segment.length == 1) {
          canvas.drawCircle(
            segment.first,
            2.0,
            Paint()
              ..style = PaintingStyle.fill
              ..color = color,
          );
        }
        segment = [];
        return;
      }
      final path = Path()..moveTo(segment.first.dx, segment.first.dy);
      for (var i = 1; i < segment.length; i++) {
        path.lineTo(segment[i].dx, segment[i].dy);
      }
      if (fill) {
        final area = Path.from(path)
          ..lineTo(segment.last.dx, size.height)
          ..lineTo(segment.first.dx, size.height)
          ..close();
        canvas.drawPath(
          area,
          Paint()
            ..style = PaintingStyle.fill
            ..shader = ui.Gradient.linear(
              Offset(0, 0),
              Offset(0, size.height),
              [color.withValues(alpha: 0.16), color.withValues(alpha: 0.02)],
            ),
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = fill ? 2.0 : 1.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color,
      );
      segment = [];
    }

    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final speed = valueOf(slot);
      if (speed == null || slot.online == null) {
        flush();
        continue;
      }
      segment.add(
        Offset((i + 0.5) * slotW, size.height - _y(speed, size.height)),
      );
    }
    flush();
  }

  void _paintHover(Canvas canvas, Size size, double slotW) {
    if (hoverIndex == null) return;
    final i = hoverIndex!;
    if (i < 0 || i >= slots.length) return;
    final x = (i + 0.5) * slotW;
    final state = _stateOf(slots[i]);
    final guideColor = switch (state) {
      _SlotState.online => online,
      _SlotState.offline => offline,
      _SlotState.unknown => unknown,
    };
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = guideColor.withValues(alpha: 0.85),
    );

    void dot(double? speed, Color color) {
      if (speed == null) return;
      final y = size.height - _y(speed, size.height);
      canvas.drawCircle(
        Offset(x, y),
        4.0,
        Paint()
          ..style = PaintingStyle.fill
          ..color = color,
      );
      canvas.drawCircle(
        Offset(x, y),
        4.0,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..color = Colors.white,
      );
    }

    dot(slots[i].plotRx, down);
    dot(slots[i].plotTx, up);
  }

  static _SlotState _stateOf(_Slot slot) {
    if (slot.sampleCount <= 0 || slot.online == null) return _SlotState.unknown;
    return slot.online! ? _SlotState.online : _SlotState.offline;
  }

  /// 线性纵轴：上下行按同一峰值比例画高，差距不会被对数刻度压扁。
  double _y(double speed, double full) {
    final pad = 2.0;
    if (maxSpeed <= 0) return pad;
    final factor = (speed / maxSpeed).clamp(0.0, 1.0);
    return pad + (full - pad * 2) * factor;
  }

  @override
  bool shouldRepaint(covariant _LinePainter oldDelegate) {
    return oldDelegate.slots != slots ||
        oldDelegate.hoverIndex != hoverIndex ||
        oldDelegate.maxSpeed != maxSpeed ||
        oldDelegate.online != online ||
        oldDelegate.offline != offline ||
        oldDelegate.unknown != unknown ||
        oldDelegate.down != down ||
        oldDelegate.up != up;
  }
}

enum _SlotState { online, offline, unknown }

/// 图内浮动提示：贴在悬停点附近，不占图表外布局。
class _HoverTip extends StatelessWidget {
  const _HoverTip({
    required this.slot,
    required this.index,
    required this.slotCount,
    required this.plotWidth,
  });

  final _Slot slot;
  final int index;
  final int slotCount;
  final double plotWidth;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final border = SemanticColors.border(context);
    final danger = SemanticColors.danger(context);
    final ok = SemanticColors.ok(context);
    final isOffline = slot.online == false;
    final x = (index + 0.5) * (plotWidth / math.max(1, slotCount));
    final tipW = math.min(220.0, plotWidth * 0.55);
    // 靠近右缘时翻到左侧，避免裁切。
    final preferred = x + tipW + 12 > plotWidth ? x - tipW - 10 : x + 10;
    final maxLeft = math.max(0.0, plotWidth - tipW);
    final left = preferred < 0
        ? 0.0
        : (preferred > maxLeft ? maxLeft : preferred);
    const top = 8.0;

    final isUnknown = slot.sampleCount <= 0 || slot.online == null;
    final unknown = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8B949E)
        : const Color(0xFF6E7781);
    final statusColor = isOffline
        ? danger
        : (slot.online == true ? ok : unknown);
    final speedLine = slot.hasSpeed
        ? '↓ ${formatRateBps(slot.peakRx)}  ↑ ${formatRateBps(slot.peakTx)}'
        : (isUnknown ? '未记录' : '未记录网速');
    final tipBorder = isOffline
        ? danger.withValues(alpha: 0.55)
        : (isUnknown ? unknown.withValues(alpha: 0.55) : border);

    return Positioned(
      left: left,
      top: top,
      width: tipW,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface
                .withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border.all(color: tipBorder),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    slot.statusLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_hm(slot.start)} – ${_hm(slot.end)}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                speedLine,
                style: TextStyle(
                  fontSize: 12,
                  fontFamily: 'Menlo',
                  fontFamilyFallback: const ['Consolas', 'Courier New'],
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

class _SpeedAxis extends StatelessWidget {
  const _SpeedAxis({required this.maxSpeed, required this.color});

  final double maxSpeed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 10.5, color: color, height: 1.1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            maxSpeed > 0 ? formatRateBps(maxSpeed) : '—',
            textAlign: TextAlign.right,
            style: style,
          ),
        ),
        const Spacer(),
        Text('0', style: style),
      ],
    );
  }
}

class _TimeAxis extends StatelessWidget {
  const _TimeAxis({
    required this.start,
    required this.end,
    required this.window,
    required this.color,
  });

  final DateTime start;
  final DateTime end;
  final Duration window;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final spanMs = math.max(1, end.difference(start).inMilliseconds);
    final step = _tickStep(window);
    final labels = <(double, String)>[];

    // 对齐到 step 边界后再步进。
    final startMs = start.millisecondsSinceEpoch;
    final stepMs = step.inMilliseconds;
    var tMs = ((startMs + stepMs - 1) ~/ stepMs) * stepMs;
    while (tMs < end.millisecondsSinceEpoch) {
      final frac = (tMs - startMs) / spanMs;
      if (frac > 0.06 && frac < 0.94) {
        final t = DateTime.fromMillisecondsSinceEpoch(tMs);
        labels.add((frac, _label(t, window)));
      }
      tMs += stepMs;
    }

    return SizedBox(
      height: 16,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _agoLabel(window),
              style: TextStyle(fontSize: 11, color: color),
            ),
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

  static Duration _tickStep(Duration window) {
    final m = window.inMinutes;
    if (m <= 30) return const Duration(minutes: 5);
    if (m <= 60) return const Duration(minutes: 10);
    if (m <= 180) return const Duration(minutes: 30);
    if (m <= 360) return const Duration(hours: 1);
    if (m <= 720) return const Duration(hours: 2);
    return const Duration(hours: 6);
  }

  static String _agoLabel(Duration window) {
    final m = window.inMinutes;
    if (m < 60) return '$m分钟前';
    final h = window.inHours;
    if (window.inMinutes == h * 60) return '$h小时前';
    return '${window.inHours}小时${window.inMinutes % 60}分前';
  }

  static String _label(DateTime t, Duration window) {
    final hm =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    if (window.inHours >= 12 && t.minute == 0) {
      return '${t.hour.toString().padLeft(2, '0')}:00';
    }
    return hm;
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.online,
    required this.offline,
    required this.unknown,
    required this.down,
    required this.up,
  });

  final Color online;
  final Color offline;
  final Color unknown;
  final Color down;
  final Color up;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _LineLeg(color: down, label: '下行', muted: muted),
        _LineLeg(color: up, label: '上行', muted: muted),
        _LegSwatch(color: online, label: '有网', muted: muted, solid: true),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(
              size: const Size(14, 12),
              painter: _BandSwatchPainter(color: offline, striped: true),
            ),
            const SizedBox(width: 6),
            Text('断网', style: TextStyle(fontSize: 11.5, color: muted)),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CustomPaint(
              size: const Size(14, 12),
              painter: _BandSwatchPainter(color: unknown, striped: true),
            ),
            const SizedBox(width: 6),
            Text('未记录', style: TextStyle(fontSize: 11.5, color: muted)),
          ],
        ),
      ],
    );
  }
}

class _LineLeg extends StatelessWidget {
  const _LineLeg({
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
          width: 16,
          height: 3,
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

class _LegSwatch extends StatelessWidget {
  const _LegSwatch({
    required this.color,
    required this.label,
    required this.muted,
    this.solid = false,
  });

  final Color color;
  final String label;
  final Color muted;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 12,
          decoration: BoxDecoration(
            color: solid ? color.withValues(alpha: 0.85) : color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 11.5, color: muted)),
      ],
    );
  }
}

class _BandSwatchPainter extends CustomPainter {
  _BandSwatchPainter({required this.color, this.striped = false});

  final Color color;
  final bool striped;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(2),
    );
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.fill
        ..color = color.withValues(alpha: striped ? 0.22 : 0.85),
    );
    if (striped) {
      canvas.save();
      canvas.clipRRect(r);
      final stripe = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = color.withValues(alpha: 0.7);
      for (var d = -size.height; d < size.width + size.height; d += 3.5) {
        canvas.drawLine(
          Offset(d, size.height),
          Offset(d + size.height, 0),
          stripe,
        );
      }
      canvas.restore();
    }
    canvas.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _BandSwatchPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.striped != striped;
}
