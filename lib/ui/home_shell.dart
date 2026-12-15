/// 应用主框架：侧边导航 + 内容区 + 状态栏。
/// 壳层本身不监听 controller；侧栏/底栏各自订阅切片，避免 1s 刷新整树闪烁。
library;

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../services/app_controller.dart';
import 'pages/app_update_dialog.dart';
import 'pages/arp_page.dart';
import 'pages/block_list_page.dart';
import 'pages/connection_page.dart';
import 'pages/basic_info_page.dart';
import 'pages/conntrack_page.dart';
import 'pages/logs_page.dart';
import 'pages/persistence_page.dart';
import 'pages/rules_page.dart';
import 'pages/sn_password_page.dart';
import 'pages/terminal_page.dart';
import 'pages/wan_health_page.dart';
import 'theme.dart';
import 'widgets/common.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  AppController get c => widget.controller;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      BlockListPage(controller: c),
      PersistencePage(controller: c),
      RulesPage(controller: c),
      ArpPage(controller: c),
      ConntrackPage(controller: c, active: _index == 4),
      TerminalPage(controller: c, active: _index == 5),
      LogsPage(controller: c, active: _index == 6),
      WanHealthPage(controller: c, active: _index == 7),
      BasicInfoPage(controller: c),
      SnPasswordPage(controller: c),
    ];

    return Scaffold(
      body: Row(
        children: [
          _SideNav(
            index: _index,
            onSelect: (i) => setState(() => _index = i),
            controller: c,
          ),
          VerticalDivider(width: 1, color: SemanticColors.border(context)),
          Expanded(
            child: Column(
              children: [
                Expanded(
                  child: IndexedStack(
                    index: _index,
                    children: [
                      for (var i = 0; i < pages.length; i++)
                        ExcludeFocus(
                          excluding: i != _index,
                          child: pages[i],
                        ),
                    ],
                  ),
                ),
                _BottomBar(controller: c),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.connected});

  final bool connected;

  @override
  Widget build(BuildContext context) {
    final color = connected ? SemanticColors.ok(context) : SemanticColors.muted(context);
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: connected
            ? [BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 6, spreadRadius: 0)]
            : null,
      ),
    );
  }
}

class _SideNav extends StatelessWidget {
  const _SideNav({required this.index, required this.onSelect, required this.controller});

  final int index;
  final ValueChanged<int> onSelect;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final items = const [
      (Icons.shield_outlined, '封禁列表'),
      (Icons.save_outlined, '持久化'),
      (Icons.dns_outlined, '现网规则'),
      (Icons.lan_outlined, 'ARP / 接口'),
      (Icons.hub_outlined, '实时连接'),
      (Icons.terminal, '终端'),
      (Icons.article_outlined, '运行日志'),
      (Icons.public_outlined, '公网健康'),
      (Icons.info_outline, '基本信息'),
      (Icons.lock_outline, '密码推算'),
    ];
    return Container(
      width: AppTokens.sideNavWidth,
      color: SemanticColors.nav(context),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 22),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  const AppLogo(size: 32),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '小米封禁管理',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            height: 1.15,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '小米路由器',
                          style: TextStyle(fontSize: 11, letterSpacing: 0.2, height: 1.2),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                '工作区',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: muted,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: Listenable.merge([controller.targetsTick, controller.updateTick]),
              builder: (context, _) {
                final badge = controller.targets.where((e) => e.enabled).length +
                    controller.domains.where((e) => e.enabled).length;
                return Column(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      _NavTile(
                        icon: items[i].$1,
                        label: items[i].$2,
                        selected: index == i,
                        onTap: () => onSelect(i),
                        badge: i == 0
                            ? badge
                            : i == 8 && controller.updateAvailable
                                ? 1
                                : null,
                      ),
                  ],
                );
              },
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: _SidebarStatusCard(controller: controller),
            ),
          ],
        ),
      ),
    );
  }
}

/// 侧栏底部：WAN 状态 + 连接入口合并为一块。
class _SidebarStatusCard extends StatelessWidget {
  const _SidebarStatusCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([controller.sessionTick, controller.wanTick]),
      builder: (context, _) {
        final connected = controller.connected;
        final muted = SemanticColors.muted(context);
        final scheme = Theme.of(context).colorScheme;
        final ok = SemanticColors.ok(context);
        final border = connected
            ? ok.withValues(alpha: 0.35)
            : SemanticColors.border(context);
        final bg = connected
            ? ok.withValues(alpha: 0.08)
            : SemanticColors.surfaceMuted(context);

        final host = controller.profile.host.trim();
        final connectLabel = connected
            ? (host.isEmpty ? '已连接' : host)
            : '连接路由器';
        final tooltip = connected
            ? '已连接 ${controller.profile.transport.label} · $host（点击管理）'
            : '连接路由器';

        final showWan = connected;
        final iface = controller.wanIface.isEmpty ? 'WAN' : controller.wanIface;
        final ip = controller.wanIp.trim();
        final down = controller.wanSpeedReady ? formatRateBps(controller.wanRxBps) : '—';
        final up = controller.wanSpeedReady ? formatRateBps(controller.wanTxBps) : '—';

        return Tooltip(
          message: tooltip,
          waitDuration: const Duration(milliseconds: 400),
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              onTap: () => showConnectionDialog(context, controller),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showWan) ...[
                      Text(
                        'WAN · $iface',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: muted,
                          letterSpacing: 0.2,
                        ),
                      ),
                      if (ip.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          ip,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            fontFamily: 'Menlo',
                            fontFamilyFallback: ['Consolas', 'Courier New'],
                            height: 1.2,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      _WanRateRow(label: '上行', value: up),
                      const SizedBox(height: 4),
                      _WanRateRow(label: '下行', value: down),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: border.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                    Row(
                      children: [
                        StatusDot(connected: connected),
                        const SizedBox(width: 8),
                        Icon(
                          Icons.settings_ethernet_outlined,
                          size: 14,
                          color: connected ? ok : scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            connectLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: connected ? ok : muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WanRateRow extends StatelessWidget {
  const _WanRateRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return Row(
      children: [
        SizedBox(
          width: 28,
          child: Text(label, style: TextStyle(fontSize: 11.5, color: muted)),
        ),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              fontFamily: 'Menlo',
              fontFamilyFallback: ['Consolas', 'Courier New'],
              height: 1.2,
            ),
          ),
        ),
      ],
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? badge;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: selected ? scheme.primary.withValues(alpha: 0.10) : Colors.transparent,
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          onTap: onTap,
          child: Stack(
            children: [
              if (selected)
                Positioned(
                  left: 0,
                  top: 10,
                  bottom: 10,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 16,
                      color: selected ? scheme.primary : SemanticColors.muted(context),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                    ),
                    if (badge != null && badge! > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: SemanticColors.danger(context).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        ),
                        child: Text(
                          '$badge',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: SemanticColors.danger(context),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
          controller.sessionTick,
          controller.snapshotTick,
          controller.updateTick,
        ]),
      builder: (context, _) {
        final muted = SemanticColors.muted(context);
        final scheme = Theme.of(context).colorScheme;
        final healthColor = _healthColor(context, controller.health);
        return Container(
          height: AppTokens.bottomBarHeight,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: SemanticColors.nav(context),
            border: Border(top: BorderSide(color: SemanticColors.border(context))),
          ),
          child: Row(
            children: [
              if (controller.busy || controller.backgroundWorking) ...[
                SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 1.8, color: scheme.primary),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    controller.statusMessage ?? '正在执行…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.primary),
                  ),
                ),
              ] else if (controller.lastError != null) ...[
                Icon(Icons.error_outline, size: 14, color: SemanticColors.danger(context)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    controller.lastError!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: SemanticColors.danger(context)),
                  ),
                ),
              ] else ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: healthColor, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    controller.connected
                        ? '${controller.healthLabel}${controller.healthDetail == null ? '' : ' · ${controller.healthDetail}'}'
                        : '就绪 · 点击左下角「连接」登录路由器',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ),
              ],
              if (controller.updateAvailable) ...[
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () => showAppUpdateDialog(context, controller),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '有新版本 ${controller.latestRelease?.version ?? ''}',
                    style: TextStyle(fontSize: 12, color: scheme.primary),
                  ),
                ),
              ],
              if (controller.snapshot != null) ...[
                const SizedBox(width: 12),
                Text(
                  '更新于 ${formatHms(controller.snapshot!.takenAt)} · ${controller.snapshot!.rules.length} 条',
                  style: TextStyle(fontSize: 11.5, color: muted),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static Color _healthColor(BuildContext context, HealthState health) {
    switch (health) {
      case HealthState.healthy:
        return SemanticColors.ok(context);
      case HealthState.degraded:
        return SemanticColors.warn(context);
      case HealthState.down:
        return SemanticColors.danger(context);
      case HealthState.unknown:
        return SemanticColors.muted(context);
    }
  }
}
