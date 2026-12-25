/// 开机（登录）自启动：Windows 注册表 Run 键 / macOS LaunchAgent / Linux XDG autostart。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';

class LaunchAtStartup {
  LaunchAtStartup({
    String? executable,
    Map<String, String>? environment,
  })  : _executable = executable ?? Platform.resolvedExecutable,
        _env = environment ?? Platform.environment;

  final String _executable;
  final Map<String, String> _env;

  /// 注册表值名 / plist Label / desktop 文件名（勿随意改，否则旧条目无法清理）。
  static const appName = 'Xiaomi Firewall Manager';
  static const _windowsValueName = 'XiaomiFirewallManager';
  static const _macLabel = 'com.luna.xiaomiRouterFirewall.autostart';
  static const _linuxFileName = 'xiaomi-router-firewall.desktop';
  static const _windowsRunKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

  bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Future<bool> isEnabled() async {
    if (!isSupported) return false;
    try {
      if (Platform.isWindows) {
        final r = await Process.run('reg', [
          'query',
          _windowsRunKey,
          '/v',
          _windowsValueName,
        ]);
        return r.exitCode == 0;
      }
      return _autostartFile().existsSync();
    } catch (e) {
      debugPrint('[AUTOSTART] 读取状态失败：$e');
      return false;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    if (!isSupported) {
      throw UnsupportedError('当前平台不支持开机启动');
    }
    if (Platform.isWindows) {
      final args = enabled
          ? [
              'add',
              _windowsRunKey,
              '/v',
              _windowsValueName,
              '/t',
              'REG_SZ',
              '/d',
              '"$_executable"',
              '/f',
            ]
          : ['delete', _windowsRunKey, '/v', _windowsValueName, '/f'];
      final r = await Process.run('reg', args);
      if (r.exitCode != 0 && (enabled || await isEnabled())) {
        throw ProcessException(
          'reg',
          args,
          '${r.stderr}'.trim().isEmpty ? '${r.stdout}'.trim() : '${r.stderr}'.trim(),
          r.exitCode,
        );
      }
      return;
    }
    final file = _autostartFile();
    if (!enabled) {
      if (file.existsSync()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(
      Platform.isMacOS
          ? buildMacLaunchAgentPlist(label: _macLabel, appBundlePath: _macAppBundlePath())
          : buildLinuxDesktopEntry(name: appName, executable: _executable),
    );
  }

  /// 已启用时把自启动条目指向当前可执行文件（应对重装到其他目录 / 移动 .app）。
  Future<void> refreshIfEnabled() async {
    if (!isSupported || !await isEnabled()) return;
    try {
      await setEnabled(true);
    } catch (e) {
      debugPrint('[AUTOSTART] 刷新自启动路径失败：$e');
    }
  }

  File _autostartFile() {
    final home = _env['HOME'] ?? '';
    if (Platform.isMacOS) {
      return File('$home/Library/LaunchAgents/$_macLabel.plist');
    }
    final xdg = _env['XDG_CONFIG_HOME'];
    final configDir = (xdg != null && xdg.isNotEmpty) ? xdg : '$home/.config';
    return File('$configDir/autostart/$_linuxFileName');
  }

  /// .../Foo.app/Contents/MacOS/Foo -> .../Foo.app
  String _macAppBundlePath() {
    final idx = _executable.lastIndexOf('.app/Contents/MacOS/');
    return idx < 0 ? _executable : _executable.substring(0, idx + 4);
  }

  @visibleForTesting
  static String buildMacLaunchAgentPlist({
    required String label,
    required String appBundlePath,
  }) {
    final program = appBundlePath.endsWith('.app')
        ? '''
    <string>/usr/bin/open</string>
    <string>${_xmlEscape(appBundlePath)}</string>'''
        : '''
    <string>${_xmlEscape(appBundlePath)}</string>''';
    return '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${_xmlEscape(label)}</string>
  <key>ProgramArguments</key>
  <array>
$program
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
''';
  }

  @visibleForTesting
  static String buildLinuxDesktopEntry({
    required String name,
    required String executable,
  }) {
    final quoted = '"${executable.replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\${m[0]}')}"';
    return '''
[Desktop Entry]
Type=Application
Name=$name
Exec=$quoted
Terminal=false
X-GNOME-Autostart-enabled=true
''';
  }

  static String _xmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
