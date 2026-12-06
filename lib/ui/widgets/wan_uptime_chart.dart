/// 近 24 小时公网在线时间线（Flutter 原生绘制，按像素桶聚合）。
library;

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// 绿=有网，灰=无网，浅底=未采样。
///
/// 原先用 WebView + ECharts heatmap；在 Windows 上遇到约 1.7 万采样点时
/// setOption 会卡死/空白。这里改为 CustomPainter，按可视宽度聚合成桶。
class WanUptimeChart extends StatefulWidget {
  const WanUptimeChart({
    super.key,
    required this.series,
    this.times = const [],
    this.active = true,
    this.height = 72,
  });

  /// 每次探测结果；与 [times] 等长时按真实时间打标签。
  final List<bool?> series;
  final List<DateTime> times;

  /// 保留参数：页面不可见时可跳过重绘（父级 IndexedStack 控制）。
  final bool active;
  final double height;

  @override
  State<WanUptimeChart> createState() => _WanUptimeChartState();
}

class _WanUptimeChartState extends State<WanUptimeChart> {
  int? _hoverBucket;
  List<_Bucket> _buckets = const [];
  int _bucketCount = 0;
  int _sourceLen = -1;
  bool? _sourceLast;
  DateTime? _sourceLastTime;

  @override
  Widget build(BuildContext context) {
    final border = SemanticColors.border(context);
    final unknown = SemanticColors.surfaceMuted(context);
    final muted = SemanticColors.muted(context);
    final online = SemanticColors.ok(context);
    final offline = SemanticColors.muted(context).withValues(alpha: 0.45);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border.all(color: border),
            color: unknown,
          ),
          clipBehavior: Clip.antiAlias,
          child: widget.series.isEmpty
              ? Center(
                  child: Text('暂无采样', style: TextStyle(fontSize: 12, color: muted)),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final count = width.isFinite && width > 1
                        ? width.floor().clamp(48, 1440)
                        : 288;
                    _ensureBuckets(count);

                    final hover = (_hoverBucket != null &&
                            _hoverBucket! >= 0 &&
                            _hoverBucket! < _buckets.length)
                        ? _buckets[_hoverBucket!]
                        : null;

                    return MouseRegion(
                      onExit: (_) {
                        if (_hoverBucket != null) {
                          setState(() => _hoverBucket = null);
                        }
                      },
                      onHover: (e) {
                        if (width <= 0) return;
                        final idx =
                            (e.localPosition.dx / width * count).floor().clamp(
                                  0,
                                  count - 1,
                                );
                        if (idx != _hoverBucket) {
                          setState(() => _hoverBucket = idx);
                        }
                      },
                      child: Tooltip(
                        message: hover == null ? '' : _tooltipText(hover),
                        waitDuration: const Duration(milliseconds: 120),
                        child: CustomPaint(
                          size: Size(width, constraints.maxHeight),
                          painter: _TimelinePainter(
                            buckets: _buckets,
                            online: online,
                            offline: offline,
                            unknown: unknown,
                            hoverIndex: _hoverBucket,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text('24小时前', style: TextStyle(fontSize: 11, color: muted)),
            const Spacer(),
            Text('现在', style: TextStyle(fontSize: 11, color: muted)),
          ],
        ),
      ],
    );
  }

  void _ensureBuckets(int count) {
    final last = widget.series.isEmpty ? null : widget.series.last;
    final lastTime = widget.times.isEmpty ? null : widget.times.last;
    final changed = count != _bucketCount ||
        widget.series.length != _sourceLen ||
        last != _sourceLast ||
        lastTime != _sourceLastTime;
    if (!changed && _buckets.length == count) return;

    _bucketCount = count;
    _sourceLen = widget.series.length;
    _sourceLast = last;
    _sourceLastTime = lastTime;
    _buckets = _buildBuckets(
      series: widget.series,
      times: widget.times,
      bucketCount: count,
    );
  }

  static List<_Bucket> _buildBuckets({
    required List<bool?> series,
    required List<DateTime> times,
    required int bucketCount,
  }) {
    final now = DateTime.now();
    final start = now.subtract(const Duration(hours: 24));
    final spanMs = now.difference(start).inMilliseconds;
    final buckets = List<_Bucket>.generate(
      bucketCount,
      (i) {
        final t0 = start.add(Duration(milliseconds: spanMs * i ~/ bucketCount));
        final t1 = start
            .add(Duration(milliseconds: spanMs * (i + 1) ~/ bucketCount));
        return _Bucket(start: t0, end: t1);
      },
    );

    for (var i = 0; i < series.length; i++) {
      final t = i < times.length
          ? times[i]
          : now.subtract(Duration(seconds: 5 * (series.length - 1 - i)));
      var idx = ((t.difference(start).inMilliseconds) * bucketCount / spanMs)
          .floor();
      if (idx < 0) continue;
      if (idx >= bucketCount) idx = bucketCount - 1;
      buckets[idx].add(series[i]);
    }
    return buckets;
  }

  static String _tooltipText(_Bucket b) {
    final st = b.online == null
        ? '尚未采样'
        : (b.online! ? '有网' : '无网');
    final label = _formatLabel(b.start);
    if (b.sampleCount <= 0) return '$label · $st';
    return '$label · $st · ${b.sampleCount} 次';
  }

  static String _formatLabel(DateTime t) {
    return '${t.month.toString().padLeft(2, '0')}-'
        '${t.day.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
  }
}

class _Bucket {
  _Bucket({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
  bool? online;
  int sampleCount = 0;

  void add(bool? v) {
    if (v == null) return;
    sampleCount++;
    // 突出掉线：桶内任一点无网 → 显示无网；否则有网。
    if (v == false) {
      online = false;
    } else {
      online ??= true;
    }
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    required this.buckets,
    required this.online,
    required this.offline,
    required this.unknown,
    required this.hoverIndex,
  });

  final List<_Bucket> buckets;
  final Color online;
  final Color offline;
  final Color unknown;
  final int? hoverIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (buckets.isEmpty || size.width <= 0 || size.height <= 0) return;
    final n = buckets.length;
    final w = size.width / n;
    final paint = Paint()..style = PaintingStyle.fill;

    for (var i = 0; i < n; i++) {
      final b = buckets[i];
      paint.color = switch (b.online) {
        true => online,
        false => offline,
        null => unknown,
      };
      canvas.drawRect(Rect.fromLTWH(i * w, 0, w + 0.5, size.height), paint);
    }

    if (hoverIndex != null && hoverIndex! >= 0 && hoverIndex! < n) {
      final hx = hoverIndex! * w;
      final hoverPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0x59000000);
      canvas.drawRect(Rect.fromLTWH(hx, 0, w, size.height), hoverPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TimelinePainter oldDelegate) {
    return oldDelegate.buckets != buckets ||
        oldDelegate.hoverIndex != hoverIndex ||
        oldDelegate.online != online ||
        oldDelegate.offline != offline ||
        oldDelegate.unknown != unknown;
  }
}
