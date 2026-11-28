/// 公网健康页：近 24h 连通时间线与探测状态。
library;

import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/wan_uptime_chart.dart';

class WanHealthPage extends StatelessWidget {
  const WanHealthPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.sessionTick,
        controller.wanTick,
        controller.wanUptimeTick,
      ]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = controller;
    final muted = SemanticColors.muted(context);
    final summary = c.wanUptime.summary();
    final series = c.wanUptime.series();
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
                      InfoRow(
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
                WanUptimeChart(series: series, height: 96),
                const SizedBox(height: 8),
                Text(
                  '绿=有网 · 灰=无网 · 浅色=未采样',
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
    ({int onlineMinutes, int sampledMinutes, double ratio}) s,
  ) {
    if (s.sampledMinutes <= 0) {
      return c.connected ? '采样中…' : '未连接';
    }
    final onlineH = s.onlineMinutes ~/ 60;
    final onlineM = s.onlineMinutes % 60;
    final pct = (s.ratio * 100).toStringAsFixed(0);
    return '采样 ${s.sampledMinutes} 分 · 在线 $onlineH小时$onlineM分（$pct%）';
  }

  String _wanIpLine(AppController c) {
    final ip = c.wanIp.trim();
    if (ip.isEmpty) return '未能读取 WAN IP';
    final iface = c.wanIface.trim();
    return iface.isEmpty ? ip : '$ip（$iface）';
  }
}
