/// 应用主框架：侧边导航 + 内容区 + 状态栏。
/// 壳层本身不监听 controller；侧栏/底栏各自订阅切片，避免 1s 刷新整树闪烁。
library;

import 'package:material_ui/material_ui.dart';

import '../models/models.dart';
import '../services/app_controller.dart';
import 'pages/block_list_page.dart';
import 'pages/connection_page.dart';
import 'pages/basic_info_page.dart';
import 'pages/rules_page.dart';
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
                      BlockListPage(controller: c),
                      RulesPage(controller: c),
                      BasicInfoPage(controller: c),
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
      (Icons.dns_outlined, '现网规则'),
      (Icons.info_outline, '基本信息'),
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
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  const AppLogo(size: 36),
                  const SizedBox(width: 11),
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
                          'Xiaomi · iptables',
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
              padding: const EdgeInsets.symmetric(horizontal: 18),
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
              listenable: controller.targetsTick,
              builder: (context, _) {
                final badge = controller.targets.where((e) => e.enabled).length;
                return Column(
                  children: [
                    for (var i = 0; i < items.length; i++)
                      _NavTile(
                        icon: items[i].$1,
                        label: items[i].$2,
                        selected: index == i,
                        onTap: () => onSelect(i),
                        badge: i == 0 ? badge : null,
                      ),
                  ],
                );
              },
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ListenableBuilder(
                  listenable: controller.sessionTick,
                  builder: (context, _) => _ConnectFab(controller: controller),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 侧栏左下角：紧凑连接按钮，点击打开连接弹窗。
class _ConnectFab extends StatelessWidget {
  const _ConnectFab({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final connected = controller.connected;
    final muted = SemanticColors.muted(context);
    final scheme = Theme.of(context).colorScheme;
    final label = connected
        ? (controller.profile.host.trim().isEmpty ? '已连接' : controller.profile.host)
        : '连接';
    final tooltip = connected
        ? '已连接 ${controller.profile.transport.label} · ${controller.profile.host}（点击管理）'
        : '连接路由器';

    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Material(
        color: connected
            ? SemanticColors.ok(context).withValues(alpha: 0.10)
            : SemanticColors.surfaceMuted(context),
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTokens.radiusMd),
          onTap: () => showConnectionDialog(context, controller),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 168),
            padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(
                color: connected
                    ? SemanticColors.ok(context).withValues(alpha: 0.35)
                    : SemanticColors.border(context),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(connected: connected),
                const SizedBox(width: 8),
                Icon(
                  Icons.settings_ethernet_outlined,
                  size: 14,
                  color: connected ? SemanticColors.ok(context) : scheme.primary,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: connected ? SemanticColors.ok(context) : muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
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
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 17,
                      color: selected ? scheme.primary : SemanticColors.muted(context),
                    ),
                    const SizedBox(width: 11),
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
      listenable: Listenable.merge([controller.sessionTick, controller.snapshotTick]),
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
              if (controller.busy) ...[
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
              if (controller.snapshot != null) ...[
                const SizedBox(width: 12),
                Text(
                  '快照 ${formatHms(controller.snapshot!.takenAt)} · ${controller.snapshot!.rules.length} 条',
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
