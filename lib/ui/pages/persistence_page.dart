/// 开机持久化页：预览并同步 `/etc/firewall.user`。
library;

import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../../services/firewall_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

class PersistencePage extends StatelessWidget {
  const PersistencePage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.targetsTick,
        controller.snapshotTick,
        controller.sessionTick,
      ]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = controller;
    final snap = c.snapshot;
    final muted = SemanticColors.muted(context);
    final text = snap?.firewallUser.isNotEmpty == true
        ? snap!.firewallUser
        : FirewallService.renderPersistenceBlockStatic(
            c.targets.where((e) => e.enabled).toList(),
            domains: c.domains.where((e) => e.enabled).toList(),
          );

    return Padding(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      snap == null
                          ? '本地预览 · 连接后可同步写入路由器'
                          : '/etc/firewall.user · 更新于 ${formatHms(snap.takenAt)} · ${snap.host}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: muted),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : () => c.resyncPersistence(),
                    icon: const Icon(Icons.save_alt, size: 16),
                    label: const Text('同步写入'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : () => c.reloadFirewall(),
                    icon: const Icon(Icons.restart_alt, size: 16),
                    label: const Text('重新加载'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: SectionCard(
              expand: true,
              title: '开机持久化',
              subtitle: '受管块写入 /etc/firewall.user，重启后自动生效',
              padding: AppTokens.sectionPadding,
              child: LayoutBuilder(
                builder: (context, constraints) => MonoBlock(
                  text,
                  maxHeight: constraints.maxHeight,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
