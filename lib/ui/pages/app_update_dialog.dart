/// 检查 / 下载 / 安装 GitHub Release 更新。
library;

import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../theme.dart';

Future<void> showAppUpdateDialog(BuildContext context, AppController controller) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !controller.downloadingUpdate,
    builder: (ctx) => AppUpdateDialog(controller: controller),
  );
}

class AppUpdateDialog extends StatelessWidget {
  const AppUpdateDialog({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.updateTick,
      builder: (context, _) {
        final c = controller;
        final latest = c.latestRelease;
        final muted = SemanticColors.muted(context);
        return AlertDialog(
          title: const Text('软件更新'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoLine(label: '当前版本', value: c.currentVersion.isEmpty ? '读取中…' : c.currentVersion),
                const SizedBox(height: 8),
                InfoLine(
                  label: '最新版本',
                  value: latest?.version ?? (c.checkingUpdate ? '检查中…' : '尚未获取'),
                ),
                if (c.updateAvailable && latest != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    latest.body.isEmpty ? 'GitHub 已发布新版本，可在本机下载并安装。' : latest.body,
                    maxLines: 8,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, height: 1.5, color: muted),
                  ),
                ],
                if (c.updateAsset == null && latest != null && c.updateAvailable) ...[
                  const SizedBox(height: 10),
                  Text(
                    '当前系统没有对应安装包，请到 GitHub Releases 手动下载。',
                    style: TextStyle(fontSize: 12.5, color: SemanticColors.warn(context)),
                  ),
                ],
                if (c.updateError != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    c.updateError!,
                    style: TextStyle(fontSize: 12.5, color: SemanticColors.danger(context)),
                  ),
                ],
                if (c.downloadingUpdate) ...[
                  const SizedBox(height: 14),
                  LinearProgressIndicator(
                    value: c.updateTotalBytes > 0
                        ? (c.updateReceivedBytes / c.updateTotalBytes).clamp(0.0, 1.0)
                        : null,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _progressLabel(c),
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: c.downloadingUpdate ? null : () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
            TextButton(
              onPressed: c.checkingUpdate || c.downloadingUpdate
                  ? null
                  : () => c.checkForUpdate(),
              child: Text(c.checkingUpdate ? '检查中…' : '检查更新'),
            ),
            FilledButton(
              onPressed: !c.updateAvailable || c.updateAsset == null || c.downloadingUpdate
                  ? null
                  : () async {
                      try {
                        await c.downloadAndApplyUpdate();
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('更新失败：$e')),
                        );
                      }
                    },
              child: Text(c.downloadingUpdate ? '正在更新…' : '下载并更新'),
            ),
          ],
        );
      },
    );
  }

  static String _progressLabel(AppController c) {
    if (c.updateTotalBytes <= 0) {
      return '已下载 ${_fmtBytes(c.updateReceivedBytes)}';
    }
    return '${_fmtBytes(c.updateReceivedBytes)} / ${_fmtBytes(c.updateTotalBytes)}';
  }

  static String _fmtBytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class InfoLine extends StatelessWidget {
  const InfoLine({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(fontSize: 12.5, color: SemanticColors.muted(context)),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
