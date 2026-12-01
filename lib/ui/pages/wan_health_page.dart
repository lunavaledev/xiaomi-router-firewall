/// 公网健康页：近 24h 连通时间线与探测状态。
library;

import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/wan_uptime_chart.dart';

/// IndexedStack 保活时，非当前页不订阅高频 tick，避免后台重绘 WebView。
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
    final muted = SemanticColors.muted(context);
    final summary = c.wanUptime.summary();
    final series = c.wanUptime.series();
    final times = c.wanUptime.seriesTimes();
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
                WanUptimeChart(
                  series: series,
                  times: times,
                  active: widget.active,
                  height: 96,
                ),
                const SizedBox(height: 8),
                Text(
                  '绿=有网 · 灰=无网（每次探测各记一条）',
                  style: TextStyle(fontSize: 12, height: 1.45, color: muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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
    return '采样 ${s.sampledCount} 次 · 在线约 $onlineH小时$onlineM分（$pct%）';
  }

  String _wanIpLine(AppController c) {
    final ip = c.wanIp.trim();
    if (ip.isEmpty) return '未能读取 WAN IP';
    final iface = c.wanIface.trim();
    return iface.isEmpty ? ip : '$ip（$iface）';
  }
}
