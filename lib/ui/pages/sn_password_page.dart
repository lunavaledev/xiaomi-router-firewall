/// SN → 初始 root 密码推算页。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../../services/sn_root_password.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SnPasswordPage extends StatefulWidget {
  const SnPasswordPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SnPasswordPage> createState() => _SnPasswordPageState();
}

class _SnPasswordPageState extends State<SnPasswordPage> {
  final _snCtl = TextEditingController();
  SnRootPasswordResult? _result;
  String? _hint;

  AppController get c => widget.controller;

  @override
  void dispose() {
    _snCtl.dispose();
    super.dispose();
  }

  void _recalc([String? raw]) {
    final text = raw ?? _snCtl.text;
    final r = SnRootPassword.calculate(text);
    setState(() {
      _result = r;
      if (text.trim().isEmpty) {
        _hint = null;
      } else if (r == null) {
        _hint = 'SN 格式不正确';
      } else {
        _hint = null;
      }
    });
  }

  Future<void> _copyPassword() async {
    final pwd = _result?.password;
    if (pwd == null) return;
    await Clipboard.setData(ClipboardData(text: pwd));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制')),
    );
  }

  Future<void> _fillConnectionPassword() async {
    final pwd = _result?.password;
    if (pwd == null) return;
    c.updateProfile(password: pwd);
    await c.persist();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已填入连接密码')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final scheme = Theme.of(context).colorScheme;
    final result = _result;

    return SingleChildScrollView(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: '设备 SN',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _snCtl,
                  autofocus: true,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 14),
                  decoration: const InputDecoration(
                    hintText: '例如 36418/K1WX18287',
                    labelText: '序列号 SN',
                  ),
                  onChanged: _recalc,
                  onSubmitted: (_) => _recalc(),
                ),
                const SizedBox(height: 8),
                Text(
                  '可从机身标签或「基本信息」获取。',
                  style: TextStyle(fontSize: 12, height: 1.45, color: muted),
                ),
                if (_hint != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _hint!,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            title: '初始密码',
            child: result == null
                ? const EmptyState(
                    icon: Icons.lock_outline,
                    title: '输入 SN 后显示初始密码',
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: InfoRow(
                          label: '初始 root 密码',
                          value: result.password,
                          mono: true,
                          copyable: true,
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _copyPassword,
                        icon: const Icon(Icons.copy_outlined, size: 16),
                        label: const Text('复制'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: _fillConnectionPassword,
                        icon: const Icon(Icons.login, size: 16),
                        label: const Text('填入连接密码'),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
