/// 近 24 小时公网在线时间线（flutter_echarts 同源 ECharts）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../theme.dart';

void _log(String msg) {
  developer.log(msg, name: 'WanUptimeChart');
  // ignore: avoid_print
  print('[WanUptimeChart] $msg');
}

/// 绿=有网，灰=无网，浅底=未采样。
///
/// 官方 flutter_echarts.Echarts 在 macOS 会调用 setBackgroundColor，
/// 触发 UnimplementedError(opaque)。这里仍用同源 echarts 资源，自管 WebView。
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

  /// 页面不可见时跳过 WebView setOption，降低后台开销。
  final bool active;
  final double height;

  @override
  State<WanUptimeChart> createState() => _WanUptimeChartState();
}

class _WanUptimeChartState extends State<WanUptimeChart> {
  late final WebViewController _controller;
  bool _pageReady = false;
  bool _htmlLoading = false;
  bool _htmlLoaded = false;
  bool _chartReady = false;
  String? _lastOption;
  String? _status;
  Size _lastSize = Size.zero;
  Timer? _resizeTimer;

  @override
  void initState() {
    super.initState();
    _log('init series=${widget.series.length}');
    // 切勿调用 setBackgroundColor：macOS 未实现 opaque。
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) {
            _log('onPageFinished url=$url');
            // ignore: discarded_futures
            _onPageFinished();
          },
          onWebResourceError: (e) {
            _log(
              'web error code=${e.errorCode} desc=${e.description} type=${e.errorType}',
            );
            if (!mounted) return;
            setState(() => _status = 'WebView错误: ${e.description}');
          },
        ),
      )
      ..addJavaScriptChannel(
        'ChartLog',
        onMessageReceived: (m) => _log('js: ${m.message}'),
      );
  }

  @override
  void dispose() {
    _resizeTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadHtmlIfNeeded() async {
    if (_htmlLoading || _htmlLoaded) return;
    if (_lastSize.width < 2 || _lastSize.height < 2) return;
    _htmlLoading = true;
    setState(() => _status = '加载中…');
    _log('start load size=$_lastSize');
    try {
      final base = await getTemporaryDirectory();
      final dir = Directory('${base.path}/wan_uptime_echarts');
      await dir.create(recursive: true);
      final jsPath = '${dir.path}/echarts.min.js';
      final htmlPath = '${dir.path}/index.html';

      final jsFile = File(jsPath);
      if (!await jsFile.exists() || await jsFile.length() < 1000) {
        final js = await rootBundle.loadString('assets/echarts/echarts.min.js');
        await jsFile.writeAsString(js, flush: true);
        _log('wrote js bytes=${js.length}');
      } else {
        _log('reuse js bytes=${await jsFile.length()}');
      }

      final w = _lastSize.width.round();
      final h = _lastSize.height.round();
      await File(htmlPath).writeAsString(_chartHtml(width: w, height: h), flush: true);
      _log('wrote html=$htmlPath size=${w}x$h');
      await _controller.loadFile(htmlPath);
      _htmlLoaded = true;
    } catch (e, st) {
      _log('load failed: $e\n$st');
      if (mounted) setState(() => _status = '加载失败: $e');
    } finally {
      _htmlLoading = false;
    }
  }

  static String _chartHtml({required int width, required int height}) {
    return [
      '<!DOCTYPE html>',
      '<html>',
      '<head>',
      '<meta charset="utf-8">',
      '<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=0">',
      '<style>html,body,#chart{width:100%;height:100%;margin:0;padding:0;background:transparent;overflow:hidden;}</style>',
      '<script src="echarts.min.js"></script>',
      '</head>',
      '<body>',
      '<div id="chart"></div>',
      '<script>',
      'try {',
      "  if (typeof echarts === 'undefined') {",
      "    ChartLog.postMessage('echarts undefined after script');",
      '  } else {',
      "    ChartLog.postMessage('echarts ok version=' + (echarts.version || '?'));",
      // WKWebView 首帧常为 0x0，直接用 Flutter 布局尺寸初始化。
      '    var chart = echarts.init(document.getElementById("chart"), null, {',
      '      renderer: "canvas", width: $width, height: $height',
      '    });',
      '    window.chart = chart;',
      "    window.addEventListener('resize', function () { chart.resize(); });",
      "    ChartLog.postMessage('init size=' + chart.getWidth() + 'x' + chart.getHeight());",
      '  }',
      '} catch (e) {',
      "  ChartLog.postMessage('init error: ' + e);",
      '}',
      '</script>',
      '</body>',
      '</html>',
    ].join('\n');
  }

  Future<void> _onPageFinished() async {
    _pageReady = true;
    await _waitForNonZeroSizeThenApply();
  }

  Future<void> _waitForNonZeroSizeThenApply() async {
    // 先用 Flutter 已知尺寸强制 resize，避免 WKWebView 长时间 0x0。
    if (_lastSize.width > 1 && _lastSize.height > 1) {
      final w = _lastSize.width.round();
      final h = _lastSize.height.round();
      try {
        await _controller.runJavaScript(
          'try { chart.resize({width:$w,height:$h}); } catch (e) {}',
        );
      } catch (_) {}
    }
    for (var i = 0; i < 20; i++) {
      if (!mounted || !_pageReady) return;
      try {
        final fw = _lastSize.width.round();
        final fh = _lastSize.height.round();
        await _controller.runJavaScript(
          fw > 1 && fh > 1
              ? 'try { chart.resize({width:$fw,height:$fh}); } catch (e) {}'
              : 'try { chart.resize(); } catch (e) {}',
        );
        final probe = await _controller.runJavaScriptReturningResult(
          "(function(){try{return JSON.stringify({w:window.chart?chart.getWidth():-1,h:window.chart?chart.getHeight():-1});}catch(e){return String(e);}})()",
        );
        _log('resize try#$i probe=$probe');
        final text = probe.toString();
        final match = RegExp(r'"w":([0-9.]+)').firstMatch(text);
        final w = match == null ? 0.0 : double.tryParse(match.group(1)!) ?? 0.0;
        if (w > 1) {
          _chartReady = true;
          await _applyOption(force: true);
          if (mounted) setState(() => _status = null);
          return;
        }
      } catch (e) {
        _log('resize try#$i failed: $e');
      }
      await Future<void>.delayed(Duration(milliseconds: 50 + i * 25));
    }
    _log('chart still zero size after retries');
    if (mounted) setState(() => _status = '图表尺寸为 0，请切换页面重试');
  }

  @override
  void didUpdateWidget(covariant WanUptimeChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active &&
        (oldWidget.active != widget.active ||
            !_listEquals(oldWidget.series, widget.series) ||
            !_timesEquals(oldWidget.times, widget.times))) {
      _log('series updated len=${widget.series.length}');
      // ignore: discarded_futures
      _applyOption();
    }
  }

  bool _listEquals(List<bool?> a, List<bool?> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _timesEquals(List<DateTime> a, List<DateTime> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<void> _applyOption({bool force = false}) async {
    if (!widget.active || !_pageReady || !mounted) {
      _log('apply skip active=${widget.active} pageReady=$_pageReady');
      return;
    }
    final option = _buildOption(
      series: widget.series,
      times: widget.times,
      online: SemanticColors.ok(context),
      offline: SemanticColors.muted(context).withValues(alpha: 0.45),
      unknown: SemanticColors.surfaceMuted(context),
    );
    if (!force && option == _lastOption) return;
    _lastOption = option;
    _log('setOption bytes=${option.length} points=${widget.series.length}');
    try {
      await _controller.runJavaScript(
        'try { chart.resize(); chart.setOption($option, true); '
        'ChartLog.postMessage("setOption ok w=" + chart.getWidth()); '
        '} catch (e) { ChartLog.postMessage("setOption err: " + e); }',
      );
    } catch (e) {
      _log('setOption invoke failed: $e');
      if (mounted) setState(() => _status = 'setOption失败: $e');
    }
  }

  void _onLayout(Size size) {
    final changed = (size.width - _lastSize.width).abs() >= 0.5 ||
        (size.height - _lastSize.height).abs() >= 0.5;
    _lastSize = size;
    if (!changed && _htmlLoaded) {
      return;
    }
    _log('layout size=$size');
    // ignore: discarded_futures
    _loadHtmlIfNeeded();
    if (_pageReady) {
      _resizeTimer?.cancel();
      _resizeTimer = Timer(const Duration(milliseconds: 16), () async {
        try {
          await _controller.runJavaScript('try { chart.resize(); } catch (e) {}');
          if (!_chartReady) {
            await _waitForNonZeroSizeThenApply();
          } else {
            await _applyOption(force: true);
          }
        } catch (_) {}
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final border = SemanticColors.border(context);
    final unknown = SemanticColors.surfaceMuted(context);
    final muted = SemanticColors.muted(context);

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
                    final size = Size(constraints.maxWidth, constraints.maxHeight);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _onLayout(size);
                    });
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        // 先挂上 WebView，再加载 HTML，避免 0x0 init。
                        WebViewWidget(controller: _controller),
                        if (_status != null)
                          ColoredBox(
                            color: unknown.withValues(alpha: 0.85),
                            child: Center(
                              child: Text(
                                _status!,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, color: muted),
                              ),
                            ),
                          ),
                      ],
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

  static String _cssColor(Color c) {
    final a = (c.a * 255.0).round().clamp(0, 255);
    final r = (c.r * 255.0).round().clamp(0, 255);
    final g = (c.g * 255.0).round().clamp(0, 255);
    final b = (c.b * 255.0).round().clamp(0, 255);
    if (a >= 255) {
      return '#'
          '${r.toRadixString(16).padLeft(2, '0')}'
          '${g.toRadixString(16).padLeft(2, '0')}'
          '${b.toRadixString(16).padLeft(2, '0')}';
    }
    return 'rgba($r,$g,$b,${(a / 255).toStringAsFixed(2)})';
  }

  static String _formatLabel(DateTime t) {
    return '${t.month.toString().padLeft(2, '0')}-'
        '${t.day.toString().padLeft(2, '0')} '
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}:'
        '${t.second.toString().padLeft(2, '0')}';
  }

  static String _buildOption({
    required List<bool?> series,
    required List<DateTime> times,
    required Color online,
    required Color offline,
    required Color unknown,
  }) {
    final now = DateTime.now();
    final labels = <String>[];
    final data = <List<int>>[];
    for (var i = 0; i < series.length; i++) {
      final t = i < times.length
          ? times[i]
          : now.subtract(Duration(seconds: 5 * (series.length - 1 - i)));
      labels.add(_formatLabel(t));
      final v = series[i];
      final code = v == null ? 0 : (v ? 2 : 1);
      data.add([i, 0, code]);
    }

    final labelsJson = jsonEncode(labels);
    final dataJson = jsonEncode(data);
    final onlineHex = _cssColor(online);
    final offlineHex = _cssColor(offline);
    final unknownHex = _cssColor(unknown);

    return """
{
  animation: false,
  backgroundColor: 'transparent',
  tooltip: {
    trigger: 'item',
    confine: true,
    backgroundColor: 'rgba(20,24,31,0.92)',
    borderWidth: 0,
    textStyle: { color: '#fff', fontSize: 12 },
    formatter: function (p) {
      var labels = $labelsJson;
      var idx = p.data[0];
      var code = p.data[2];
      var st = code === 2 ? '有网' : (code === 1 ? '无网' : '尚未采样');
      return (labels[idx] || '') + ' · ' + st;
    }
  },
  grid: {
    left: 0,
    right: 0,
    top: 0,
    bottom: 0,
    show: true,
    backgroundColor: '$unknownHex',
    borderWidth: 0
  },
  xAxis: {
    type: 'category',
    data: $labelsJson,
    show: false,
    splitArea: { show: false },
    splitLine: { show: false }
  },
  yAxis: {
    type: 'category',
    data: ['连通'],
    show: false,
    splitArea: { show: false },
    splitLine: { show: false }
  },
  visualMap: {
    type: 'piecewise',
    show: false,
    pieces: [
      { value: 0, color: '$unknownHex' },
      { value: 1, color: '$offlineHex' },
      { value: 2, color: '$onlineHex' }
    ]
  },
  series: [{
    type: 'heatmap',
    data: $dataJson,
    progressive: 0,
    itemStyle: { borderWidth: 0, borderColor: 'transparent' },
    emphasis: { disabled: true }
  }]
}
""";
  }
}
