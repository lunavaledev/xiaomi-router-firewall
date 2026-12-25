/// 基本信息页：路由器硬件/网口 + 本机网卡。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/network_probe.dart';
import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'app_update_dialog.dart';

class BasicInfoPage extends StatelessWidget {
  const BasicInfoPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.sessionTick,
        controller.snapshotTick,
        controller.wanTick,
        controller.updateTick,
      ]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = controller;
    final snap = c.snapshot;
    final muted = SemanticColors.muted(context);

    return SingleChildScrollView(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: '本机软件',
            actions: [
              TextButton(
                onPressed: c.checkingUpdate || c.downloadingUpdate
                    ? null
                    : () => showAppUpdateDialog(context, c),
                child: Text(
                  c.updateAvailable ? '有新版本' : '检查更新',
                ),
              ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InfoRow(
                  label: '当前版本',
                  value: c.currentVersion.isEmpty ? '读取中…' : c.currentVersion,
                  mono: true,
                ),
                const SizedBox(height: 10),
                Divider(color: SemanticColors.border(context)),
                const SizedBox(height: 10),
                InfoRow(
                  label: '最新版本',
                  value: c.latestRelease?.version ??
                      (c.checkingUpdate
                          ? '检查中…'
                          : (c.updateError == null ? '尚未检查' : '检查失败')),
                  mono: true,
                ),
                if (c.updateAvailable) ...[
                  const SizedBox(height: 10),
                  Divider(color: SemanticColors.border(context)),
                  const SizedBox(height: 10),
                  Text(
                    '可从 GitHub Releases 在软件内下载并安装更新。',
                    style: TextStyle(fontSize: 12.5, color: muted),
                  ),
                ],
                if (c.launchAtStartupSupported) ...[
                  const SizedBox(height: 10),
                  Divider(color: SemanticColors.border(context)),
                  const SizedBox(height: 4),
                  _LaunchAtStartupRow(controller: c),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            title: '硬件与系统',
            child: !c.connected
                ? const EmptyState(
                    icon: Icons.info_outline,
                    title: '尚未连接路由器',
                    hint: '连接路由器后显示。',
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      InfoRow(label: '路由器型号', value: _modelLine(c)),
                      const SizedBox(height: 10),
                      Divider(color: SemanticColors.border(context)),
                      const SizedBox(height: 10),
                      InfoRow(
                        label: '设备 SN',
                        value: _serialLine(c),
                        mono: true,
                        copyable: true,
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
                      const SizedBox(height: 10),
                      Divider(color: SemanticColors.border(context)),
                      const SizedBox(height: 10),
                      InfoRow(label: '内核版本', value: _kernelLine(c)),
                      const SizedBox(height: 10),
                      Divider(color: SemanticColors.border(context)),
                      const SizedBox(height: 10),
                      InfoRow(
                        label: '开机时长',
                        value: (snap?.uptimeSeconds ?? 0) > 0
                            ? formatUptime(snap!.uptimeSeconds)
                            : '未能读取',
                      ),
                      const SizedBox(height: 10),
                      Divider(color: SemanticColors.border(context)),
                      const SizedBox(height: 10),
                      InfoRow(
                        label: '主机指纹',
                        value: c.profile.hostFingerprint ?? '连接后记录',
                        mono: true,
                      ),
                    ],
                  ),
          ),
          if (c.connected && (snap?.interfaces.trim().isNotEmpty ?? false)) ...[
            const SizedBox(height: 10),
            SectionCard(
              title: '路由器网口',
              child: SelectableText(
                snap!.interfaces.trim(),
                style: TextStyle(
                  fontSize: 12,
                  height: 1.55,
                  fontFamily: 'Menlo',
                  fontFamilyFallback: const ['Consolas', 'Courier New'],
                  color: muted,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          const _LocalIfacesSection(),
        ],
      ),
    );
  }

  String _modelLine(AppController c) {
    final m = c.snapshot?.model.trim() ?? '';
    return m.isEmpty ? '未能读取型号' : m;
  }

  String _serialLine(AppController c) {
    final sn = c.snapshot?.serialNumber.trim() ?? '';
    return sn.isEmpty ? '未能读取 SN' : sn;
  }

  String _wanIpLine(AppController c) {
    final ip = c.wanIp.trim().isNotEmpty ? c.wanIp.trim() : (c.snapshot?.wanIp.trim() ?? '');
    if (ip.isEmpty) return '未能读取 WAN IP';
    final iface = c.wanIface.trim().isNotEmpty ? c.wanIface.trim() : (c.snapshot?.wanIface.trim() ?? '');
    return iface.isEmpty ? ip : '$ip（$iface）';
  }

  String _kernelLine(AppController c) {
    final raw = c.snapshot?.kernel ?? '';
    final k = raw.split(RegExp(r'\r?\n')).first.trim();
    return k.isEmpty ? '未能读取内核信息' : k;
  }
}

class _LocalIfacesSection extends StatefulWidget {
  const _LocalIfacesSection();

  @override
  State<_LocalIfacesSection> createState() => _LocalIfacesSectionState();
}

class _LocalIfacesSectionState extends State<_LocalIfacesSection> {
  List<LocalIface> _ifaces = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final v = await NetworkProbe.localInterfaces();
      if (!mounted) return;
      setState(() {
        _ifaces = v;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ifaces = const [];
        _loading = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final physical = _ifaces.where((i) => !i.virtual).toList();
    final virtual = _ifaces.where((i) => i.virtual).toList();

    return SectionCard(
      title: '本机网卡',
      actions: [
        if (!_loading)
          StatusPill(
            dense: true,
            label: '${physical.length} 物理 · ${virtual.length} 虚拟',
            color: SemanticColors.info(context),
          ),
        IconButton(
          tooltip: '刷新网卡',
          visualDensity: VisualDensity.compact,
          onPressed: _loading ? null : _load,
          icon: _loading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              : const Icon(Icons.refresh, size: 16),
        ),
      ],
      child: _loading && _ifaces.isEmpty
          ? const EmptyState(icon: Icons.lan_outlined, title: '正在读取本机网卡…')
          : _ifaces.isEmpty
              ? EmptyState(
                  icon: Icons.lan_outlined,
                  title: '未读到可用网卡',
                  hint: _error ?? '刷新重试。',
                  action: OutlinedButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('重新读取'),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (physical.isNotEmpty) ...[
                      const _SectionLabel(label: '物理网卡'),
                      const SizedBox(height: 6),
                      for (final i in physical) _IfaceTile(iface: i),
                    ],
                    if (virtual.isNotEmpty) ...[
                      if (physical.isNotEmpty) const SizedBox(height: 8),
                      const _SectionLabel(label: '虚拟网卡 / VPN'),
                      const SizedBox(height: 6),
                      for (final i in virtual) _IfaceTile(iface: i),
                    ],
                  ],
                ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
        color: SemanticColors.muted(context),
      ),
    );
  }
}

class _IfaceTile extends StatelessWidget {
  const _IfaceTile({required this.iface});

  final LocalIface iface;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: SemanticColors.surfaceMuted(context),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: SemanticColors.border(context)),
      ),
      child: Row(
        children: [
          Icon(
            iface.virtual ? Icons.vpn_lock_outlined : Icons.lan_outlined,
            size: 16,
            color: iface.virtual
                ? SemanticColors.warn(context)
                : Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  iface.name,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: iface.virtual ? muted : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  iface.address,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'Menlo',
                    fontFamilyFallback: const ['Consolas', 'Courier New'],
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
          StatusPill(
            dense: true,
            label: iface.virtual ? '虚拟' : '物理',
            color: iface.virtual ? SemanticColors.warn(context) : SemanticColors.ok(context),
          ),
        ],
      ),
    );
  }
}

class _LaunchAtStartupRow extends StatelessWidget {
  const _LaunchAtStartupRow({required this.controller});

  final AppController controller;

  Future<void> _toggle(BuildContext context, bool value) async {
    try {
      await controller.setLaunchAtStartup(value);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('设置开机启动失败：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '开机启动',
                style: TextStyle(fontSize: 11.5, color: muted, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                '登录系统后自动运行，已保存凭据时会自动连接路由器。',
                style: TextStyle(fontSize: 12.5, color: muted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Switch(
          value: controller.launchAtStartup,
          onChanged: controller.launchAtStartupBusy ? null : (v) => _toggle(context, v),
        ),
      ],
    );
  }
}
