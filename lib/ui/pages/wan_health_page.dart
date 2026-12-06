/// 公网健康页：近 24h 连通时间线与探测状态。
library;

import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/wan_uptime_chart.dart';

/// IndexedStack 保活时，非当前页不订阅高频 tick，避免后台无意义重绘。
final ChangeNotifier _wanHealthIdle = ChangeNotifier();

class WanHealthPage extends StatefulWidget {
  const WanHealthPage({
    super.key,
    required this.controller,
    this.active = false,
  });

  final AppController controller;
  final bool active;

  @override
  State<WanHealthPage> createState() => _WanHealthPageState();
}

class _WanHealthPageState extends State<WanHealthPage> {
  @override
  void didUpdateWidget(covariant WanHealthPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: widget.active
          ? Listenable.merge([c.sessionTick, c.wanTick, c.wanUptimeTick])
          : _wanHealthIdle,
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = widget.controller;
    final summary = c.wanUptime.summary();
    final series = c.wanUptime.series();
    final times = c.wanUptime.seriesTimes();
    final outages = c.wanUptime.outages();
    final onlineNow = c.lastPublicOnline;

    return SingleChildScrollView(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: '当前状态',
            child: !c.connected
                ? const EmptyState(
                    icon: Icons.public_off_outlined,
                    title: '尚未连接路由器',
                    hint: '连接路由器后显示。',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InfoRow(
                        label: '公网连通',
                        value: onlineNow == null
                            ? '正在探测…'
                            : (onlineNow ? '有网' : '无网'),
                      ),
                      const SizedBox(height: 10),
                      Divider(color: SemanticColors.border(context)),
                      const SizedBox(height: 10),
                      const InfoRow(
                        label: '探测频率',
                        value: '约 5 秒',
                      ),
                      const SizedBox(height: 10),
                      Divider(color: SemanticColors.border(context)),
                      const SizedBox(height: 10),
                      InfoRow(
                        label: 'WAN IP',
                        value: _wanIpLine(c),
                        mono: true,
                        copyable: true,
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            title: '近 24 小时公网在线',
            subtitle: _uptimeSubtitle(c, summary),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (summary.sampledCount > 0) ...[
                  _StatChips(
                    ratio: summary.ratio,
                    outageCount: outages.length,
                    longestOutage: _longestOutage(outages),
                    sampledMinutes: summary.sampledMinutes,
                  ),
                  const SizedBox(height: 12),
                ],
                WanUptimeChart(
                  series: series,
                  times: times,
                  active: widget.active,
                  height: 44,
                ),
                if (outages.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _OutageList(outages: outages.take(5).toList()),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Duration? _longestOutage(
    List<({DateTime start, DateTime end, int samples})> outages,
  ) {
    if (outages.isEmpty) return null;
    var best = Duration.zero;
    for (final o in outages) {
      final d = o.end.difference(o.start);
      if (d > best) best = d;
    }
    // 单点掉线：用探测间隔近似。
    if (best == Duration.zero) return const Duration(seconds: 5);
    return best;
  }

  String _uptimeSubtitle(
    AppController c,
    ({
      int onlineMinutes,
      int sampledMinutes,
      int onlineSamples,
      int sampledCount,
      double ratio,
    }) s,
  ) {
    if (s.sampledCount <= 0) {
      return c.connected ? '采样中…' : '未连接';
    }
    final onlineH = s.onlineMinutes ~/ 60;
    final onlineM = s.onlineMinutes % 60;
    final pct = (s.ratio * 100).toStringAsFixed(0);
    return '有数据时段在线约 $onlineH小时$onlineM分（$pct%）· 采样 ${s.sampledCount} 次';
  }

  String _wanIpLine(AppController c) {
    final ip = c.wanIp.trim();
    if (ip.isEmpty) return '未能读取 WAN IP';
    final iface = c.wanIface.trim();
    return iface.isEmpty ? ip : '$ip（$iface）';
  }
}

class _StatChips extends StatelessWidget {
  const _StatChips({
    required this.ratio,
    required this.outageCount,
    required this.longestOutage,
    required this.sampledMinutes,
  });

  final double ratio;
  final int outageCount;
  final Duration? longestOutage;
  final int sampledMinutes;

  @override
  Widget build(BuildContext context) {
    final sampledH = sampledMinutes ~/ 60;
    final sampledM = sampledMinutes % 60;
    final longest = longestOutage == null
        ? '—'
        : _fmtDuration(longestOutage!);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _Chip(
          label: '在线率',
          value: '${(ratio * 100).toStringAsFixed(0)}%',
          emphasize: ratio < 0.99,
        ),
        _Chip(
          label: '掉线',
          value: outageCount == 0 ? '无' : '$outageCount 次',
          emphasize: outageCount > 0,
          danger: outageCount > 0,
        ),
        _Chip(
          label: '最长中断',
          value: longest,
          emphasize: outageCount > 0,
        ),
        _Chip(
          label: '有数据',
          value: sampledH > 0 ? '$sampledH小时$sampledM分' : '$sampledM分',
        ),
      ],
    );
  }

  static String _fmtDuration(Duration d) {
    if (d.inHours > 0) {
      final m = d.inMinutes % 60;
      return m > 0 ? '${d.inHours}小时$m分' : '${d.inHours}小时';
    }
    if (d.inMinutes > 0) {
      final s = d.inSeconds % 60;
      return s > 0 ? '${d.inMinutes}分$s秒' : '${d.inMinutes}分';
    }
    return '${d.inSeconds}秒';
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.danger = false,
  });

  final String label;
  final String value;
  final bool emphasize;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final border = SemanticColors.border(context);
    final valueColor = danger
        ? SemanticColors.danger(context)
        : (emphasize
            ? Theme.of(context).colorScheme.onSurface
            : Theme.of(context).colorScheme.onSurface);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: SemanticColors.surfaceMuted(context),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 11.5, color: muted)),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _OutageList extends StatelessWidget {
  const _OutageList({required this.outages});

  final List<({DateTime start, DateTime end, int samples})> outages;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final border = SemanticColors.border(context);
    final danger = SemanticColors.danger(context);
    // 列表按时间倒序，最近掉线在上。
    final items = [...outages]..sort((a, b) => b.start.compareTo(a.start));

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '最近掉线',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: muted,
            ),
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 12, color: border),
            Row(
              children: [
                Icon(Icons.circle, size: 7, color: danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_ymdHm(items[i].start)} – ${_hm(items[i].end)}',
                    style: const TextStyle(fontSize: 12.5, height: 1.3),
                  ),
                ),
                Text(
                  _fmt(items[i].start, items[i].end),
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _ymdHm(DateTime t) =>
      '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} ${_hm(t)}';

  static String _fmt(DateTime a, DateTime b) {
    final d = b.difference(a);
    if (d.inMinutes <= 0 && d.inSeconds < 30) return '约数秒';
    if (d.inHours > 0) {
      final m = d.inMinutes % 60;
      return m > 0 ? '${d.inHours}小时$m分' : '${d.inHours}小时';
    }
    if (d.inMinutes > 0) return '${d.inMinutes}分';
    return '${d.inSeconds}秒';
  }
}
