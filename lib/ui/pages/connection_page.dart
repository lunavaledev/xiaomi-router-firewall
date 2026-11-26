/// 路由器连接弹窗（由侧栏左下角按钮打开）。
library;

import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 打开连接配置弹窗。
Future<void> showConnectionDialog(BuildContext context, AppController controller) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !controller.busy,
    builder: (ctx) => ConnectionDialog(controller: controller),
  );
}

class ConnectionDialog extends StatefulWidget {
  const ConnectionDialog({super.key, required this.controller});

  final AppController controller;

  @override
  State<ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<ConnectionDialog> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _user;
  late final TextEditingController _pass;
  bool _obscure = true;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(text: c.profile.host);
    _port = TextEditingController(text: '${c.profile.port}');
    _user = TextEditingController(text: c.profile.username);
    _pass = TextEditingController(text: c.profile.password);
    c.sessionTick.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    c.sessionTick.removeListener(_onSessionChanged);
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (!mounted) return;
    _syncFieldsFromProfile();
    setState(() {});
  }

  void _syncFieldsFromProfile() {
    final p = c.profile;
    if (_host.text != p.host) _host.text = p.host;
    final portText = '${p.port}';
    if (_port.text != portText) _port.text = portText;
    if (_user.text != p.username) _user.text = p.username;
  }

  void _commit() {
    c.updateProfile(
      host: _host.text.trim(),
      port: int.tryParse(_port.text.trim()) ?? c.profile.port,
      username: _user.text.trim(),
      password: _pass.text,
    );
  }

  Future<void> _detect() async {
    _commit();
    final gw = await c.refreshGateway();
    if (!mounted) return;
    if (gw != null) {
      _host.text = gw;
      setState(() {});
      _toast('已自动获取网关：$gw');
    } else {
      _toast('未能自动获取网关，请手动输入或扫描局域网', error: true);
    }
  }

  Future<void> _scan() async {
    final hosts = await c.scanSubnet();
    if (!mounted) return;
    if (hosts.isEmpty) {
      _toast('同网段未发现开启 SSH/Telnet 的设备', error: true);
      return;
    }
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('选择路由器地址'),
        children: [
          for (final h in hosts)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, h),
              child: Row(children: [
                Icon(Icons.router_outlined, size: 18, color: Theme.of(ctx).colorScheme.primary),
                const SizedBox(width: 10),
                Text(h, style: const TextStyle(fontFamily: 'Menlo', fontSize: 13)),
              ]),
            ),
        ],
      ),
    );
    if (picked != null) {
      _host.text = picked;
      _commit();
      setState(() {});
    }
  }

  Future<void> _connect() async {
    _commit();
    if (_host.text.trim().isEmpty) {
      _toast('请填写路由器地址', error: true);
      return;
    }
    if (_pass.text.isEmpty) {
      _toast('请填写登录密码', error: true);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    await c.connect();
    if (!mounted) return;
    if (c.connected) {
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(
        content: Text('连接成功'),
        behavior: SnackBarBehavior.floating,
        width: 420,
      ));
    } else {
      _toast(c.lastError ?? '连接失败', error: true);
    }
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      behavior: SnackBarBehavior.floating,
      backgroundColor: error ? SemanticColors.danger(context) : null,
      width: 420,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = c.profile;
    final scheme = Theme.of(context).colorScheme;
    final muted = SemanticColors.muted(context);
    final border = SemanticColors.border(context);
    final surfaceMuted = SemanticColors.surfaceMuted(context);
    final connected = c.connected;
    final statusColor = connected ? SemanticColors.ok(context) : muted;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTokens.radiusLg),
        side: BorderSide(color: border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 顶栏：品牌橙竖条 + 标题 + 状态
            DecoratedBox(
              decoration: BoxDecoration(
                color: surfaceMuted,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(AppTokens.radiusLg)),
                border: Border(bottom: BorderSide(color: border)),
              ),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 3,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(AppTokens.radiusLg),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                        child: Row(
                          children: [
                            const AppLogo(size: 32, radius: AppTokens.radiusSm),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Text(
                                    '路由器连接',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.2,
                                      height: 1.15,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    connected
                                        ? '${p.transport.label} · ${p.host.trim().isEmpty ? '已连接' : p.host}'
                                        : 'SSH / Telnet 登录',
                                    style: TextStyle(fontSize: 11.5, color: muted, height: 1.2),
                                  ),
                                ],
                              ),
                            ),
                            StatusPill(
                              dense: true,
                              label: connected ? '已连接' : '未连接',
                              color: statusColor,
                              icon: connected ? Icons.check_circle_outline : Icons.circle_outlined,
                            ),
                            IconButton(
                              tooltip: '关闭',
                              visualDensity: VisualDensity.compact,
                              onPressed: c.busy ? null : () => Navigator.of(context).pop(),
                              icon: Icon(Icons.close, size: 18, color: muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: _ConnectionForm(
                  host: _host,
                  port: _port,
                  user: _user,
                  pass: _pass,
                  obscure: _obscure,
                  onToggleObscure: () => setState(() => _obscure = !_obscure),
                  onCommit: _commit,
                  onDetect: c.busy ? null : _detect,
                  onScan: c.busy ? null : _scan,
                  transport: p.transport,
                  autoDetect: p.autoDetectGateway,
                  onTransport: (t) {
                    c.updateProfile(transport: t);
                    _port.text = '${c.profile.port}';
                    setState(() {});
                  },
                  onAutoDetect: (v) {
                    c.updateProfile(auto: v);
                    setState(() {});
                  },
                ),
              ),
            ),
            // 底栏：主操作
            DecoratedBox(
              decoration: BoxDecoration(
                color: surfaceMuted,
                borderRadius: const BorderRadius.vertical(bottom: Radius.circular(AppTokens.radiusLg)),
                border: Border(top: BorderSide(color: border)),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: SizedBox(
                  height: 38,
                  width: double.infinity,
                  child: connected
                      ? OutlinedButton.icon(
                          onPressed: c.busy ? null : c.disconnect,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: SemanticColors.danger(context),
                            side: BorderSide(
                              color: SemanticColors.danger(context).withValues(alpha: 0.45),
                            ),
                            backgroundColor: SemanticColors.danger(context).withValues(alpha: 0.06),
                          ),
                          icon: const Icon(Icons.link_off, size: 16),
                          label: const Text('断开连接'),
                        )
                      : FilledButton.icon(
                          onPressed: c.busy ? null : _connect,
                          icon: c.busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.power_settings_new, size: 16),
                          label: Text(c.busy ? '连接中…' : '连接路由器'),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionForm extends StatelessWidget {
  const _ConnectionForm({
    required this.host,
    required this.port,
    required this.user,
    required this.pass,
    required this.obscure,
    required this.onToggleObscure,
    required this.onCommit,
    required this.onDetect,
    required this.onScan,
    required this.transport,
    required this.autoDetect,
    required this.onTransport,
    required this.onAutoDetect,
  });

  final TextEditingController host;
  final TextEditingController port;
  final TextEditingController user;
  final TextEditingController pass;
  final bool obscure;
  final VoidCallback onToggleObscure;
  final VoidCallback onCommit;
  final VoidCallback? onDetect;
  final VoidCallback? onScan;
  final Transport transport;
  final bool autoDetect;
  final ValueChanged<Transport> onTransport;
  final ValueChanged<bool> onAutoDetect;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final scheme = Theme.of(context).colorScheme;
    final border = SemanticColors.border(context);
    final surfaceMuted = SemanticColors.surfaceMuted(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Panel(
          title: '网关',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: host,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontFamily: 'Menlo',
                  fontFamilyFallback: ['Consolas', 'Courier New'],
                  letterSpacing: -0.2,
                ),
                decoration: const InputDecoration(
                  hintText: '192.168.31.1',
                  isDense: true,
                  prefixIcon: Icon(Icons.router_outlined, size: 16),
                  prefixIconConstraints: BoxConstraints(minWidth: 36, minHeight: 32),
                ),
                onChanged: (_) => onCommit(),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _SoftAction(
                      onPressed: onDetect,
                      icon: Icons.travel_explore,
                      label: '自动获取',
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _SoftAction(
                      onPressed: onScan,
                      icon: Icons.radar,
                      label: '扫描局域网',
                      color: muted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Panel(
          title: '登录',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<Transport>(
                segments: const [
                  ButtonSegment(
                    value: Transport.ssh,
                    label: Text('SSH'),
                    icon: Icon(Icons.terminal, size: 15),
                  ),
                  ButtonSegment(
                    value: Transport.telnet,
                    label: Text('Telnet'),
                    icon: Icon(Icons.cable, size: 15),
                  ),
                ],
                selected: {transport},
                onSelectionChanged: (s) => onTransport(s.first),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  SizedBox(
                    width: 88,
                    child: TextField(
                      controller: port,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: '端口',
                        hintText: '22',
                        isDense: true,
                      ),
                      onChanged: (_) => onCommit(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: user,
                      style: const TextStyle(fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: '用户名',
                        hintText: 'root',
                        isDense: true,
                      ),
                      onChanged: (_) => onCommit(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: pass,
                obscureText: obscure,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  labelText: '密码',
                  hintText: 'root 登录密码',
                  isDense: true,
                  suffixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 32),
                  suffixIcon: IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    onPressed: onToggleObscure,
                    icon: Icon(
                      obscure ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                      size: 16,
                      color: muted,
                    ),
                  ),
                ),
                onChanged: (_) => onCommit(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: BoxDecoration(
            color: surfaceMuted,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border.all(color: border),
          ),
          child: SwitchListTile.adaptive(
            contentPadding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
            dense: true,
            visualDensity: VisualDensity.compact,
            value: autoDetect,
            onChanged: onAutoDetect,
            title: const Text('启动时自动获取网关', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            subtitle: Text(
              '优先物理网卡，忽略 TUN / Clash Fake-IP',
              style: TextStyle(fontSize: 11, color: muted, height: 1.25),
            ),
          ),
        ),
      ],
    );
  }
}

/// 轻量分区面板：冷灰底 + 细边框，避免弹窗里再套 Card。
class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final border = SemanticColors.border(context);
    final surfaceMuted = SemanticColors.surfaceMuted(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surfaceMuted,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: border),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: muted,
              ),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

/// 次要操作：浅色底 + 语义色文字，比 OutlinedButton 更轻。
class _SoftAction extends StatelessWidget {
  const _SoftAction({
    required this.onPressed,
    required this.icon,
    required this.label,
    required this.color,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fg = enabled ? color : color.withValues(alpha: 0.45);
    return Material(
      color: fg.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        child: Container(
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: Border.all(color: fg.withValues(alpha: 0.28)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
