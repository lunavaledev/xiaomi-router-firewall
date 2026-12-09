/// SSH 交互式终端页（xterm + dartssh2 PTY）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../theme.dart';
import 'connection_page.dart';

class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.controller,
    this.active = false,
  });

  final AppController controller;
  final bool active;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  late final Terminal _terminal;
  final TerminalController _termController = TerminalController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'ssh-terminal');

  SSHSession? _shell;
  StreamSubscription<Uint8List>? _stdoutSub;
  StreamSubscription<Uint8List>? _stderrSub;
  bool _starting = false;
  String? _error;
  int _cols = 80;
  int _rows = 24;

  AppController get _c => widget.controller;

  TerminalTargetPlatform get _termPlatform {
    if (kIsWeb) return TerminalTargetPlatform.unknown;
    if (Platform.isWindows) return TerminalTargetPlatform.windows;
    if (Platform.isMacOS) return TerminalTargetPlatform.macos;
    if (Platform.isLinux) return TerminalTargetPlatform.linux;
    if (Platform.isAndroid) return TerminalTargetPlatform.android;
    if (Platform.isIOS) return TerminalTargetPlatform.ios;
    return TerminalTargetPlatform.unknown;
  }

  @override
  void initState() {
    super.initState();
    _terminal = Terminal(
      maxLines: 10000,
      onOutput: _onTermOutput,
      onResize: _onTermResize,
      platform: _termPlatform,
    );
    _c.sessionTick.addListener(_onSessionTick);
    if (widget.active) {
      unawaited(_ensureShell());
      _requestTerminalFocus();
    }
  }

  @override
  void dispose() {
    _c.sessionTick.removeListener(_onSessionTick);
    unawaited(_tearDownShell());
    _termController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TerminalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.sessionTick.removeListener(_onSessionTick);
      widget.controller.sessionTick.addListener(_onSessionTick);
    }
    if (widget.active && !oldWidget.active) {
      unawaited(_ensureShell());
      _requestTerminalFocus();
    }
  }

  void _requestTerminalFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.active) return;
      if (!_focusNode.canRequestFocus) return;
      _focusNode.requestFocus();
    });
  }

  void _onSessionTick() {
    if (!mounted) return;
    if (!_c.connected) {
      unawaited(_tearDownShell(writeNotice: true));
      setState(() {});
      return;
    }
    if (widget.active && _shell == null && !_starting) {
      unawaited(_ensureShell());
    } else {
      setState(() {});
    }
  }

  void _onTermOutput(String data) {
    final shell = _shell;
    if (shell == null) return;
    try {
      shell.write(Uint8List.fromList(utf8.encode(data)));
    } catch (e) {
      _error = '写入失败：$e';
      if (mounted) setState(() {});
    }
  }

  void _onTermResize(int width, int height, int pixelWidth, int pixelHeight) {
    _cols = width < 1 ? 1 : width;
    _rows = height < 1 ? 1 : height;
    final shell = _shell;
    if (shell == null) return;
    try {
      shell.resizeTerminal(_cols, _rows, pixelWidth, pixelHeight);
    } catch (_) {}
  }

  Future<void> _ensureShell() async {
    if (_starting || _shell != null) return;
    if (!_c.connected) {
      setState(() => _error = null);
      return;
    }
    if (_c.profile.transport != Transport.ssh) {
      setState(() => _error = '终端目前仅支持 SSH，请在连接设置中切换为 SSH');
      return;
    }

    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      final shell = await _c.openTerminalShell(cols: _cols, rows: _rows);
      if (!mounted) {
        shell.close();
        return;
      }
      _shell = shell;
      _terminal.write('\x1b[2J\x1b[H'); // 清屏
      _stdoutSub = shell.stdout.listen(
        (data) => _terminal.write(utf8.decode(data, allowMalformed: true)),
        onError: (Object e) {
          _error = '终端输出错误：$e';
          if (mounted) setState(() {});
        },
        onDone: () {
          if (!mounted) return;
          _terminal.write('\r\n\x1b[33m[会话已结束]\x1b[0m\r\n');
          unawaited(_tearDownShell());
          setState(() {});
        },
      );
      _stderrSub = shell.stderr.listen(
        (data) => _terminal.write(utf8.decode(data, allowMalformed: true)),
      );
      _c.log('[TTY] 已打开交互式 shell ${_c.profile.username}@${_c.profile.host}');
      _requestTerminalFocus();
    } catch (e) {
      _error = '$e';
      _c.log('[TTY] 打开失败：$e');
    } finally {
      if (mounted) {
        setState(() => _starting = false);
      } else {
        _starting = false;
      }
    }
  }

  Future<void> _tearDownShell({bool writeNotice = false}) async {
    final shell = _shell;
    _shell = null;
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    if (shell != null) {
      try {
        shell.close();
      } catch (_) {}
      if (writeNotice && mounted) {
        _terminal.write('\r\n\x1b[33m[连接已断开]\x1b[0m\r\n');
      }
    }
  }

  Future<void> _reconnect() async {
    await _tearDownShell();
    _terminal.write('\r\n\x1b[36m[重新连接…]\x1b[0m\r\n');
    await _ensureShell();
  }

  @override
  Widget build(BuildContext context) {
    final connected = _c.connected;
    final muted = SemanticColors.muted(context);
    final canUse = connected && _c.profile.transport == Transport.ssh;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: AppTokens.pagePadding.copyWith(bottom: 8),
          child: Row(
            children: [
              const Text(
                '终端',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 10),
              Text(
                canUse
                    ? '${_c.profile.username}@${_c.profile.host}'
                    : (connected ? '当前为 Telnet' : '未连接'),
                style: TextStyle(fontSize: 12.5, color: muted),
              ),
              const Spacer(),
              if (_starting)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else ...[
                TextButton.icon(
                  onPressed: canUse && !_starting ? _reconnect : null,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重连'),
                ),
                const SizedBox(width: 4),
                TextButton.icon(
                  onPressed: connected
                      ? null
                      : () => showConnectionDialog(context, _c),
                  icon: const Icon(Icons.link, size: 16),
                  label: Text(connected ? '已连接' : '去连接'),
                ),
              ],
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Text(
              _error!,
              style: TextStyle(fontSize: 12.5, color: SemanticColors.danger(context)),
            ),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFF0B0E14),
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: SemanticColors.border(context)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                child: !canUse && _shell == null
                    ? _TerminalEmpty(
                        connected: connected,
                        isTelnet: connected && _c.profile.transport == Transport.telnet,
                        onConnect: () => showConnectionDialog(context, _c),
                      )
                    : TerminalView(
                        _terminal,
                        controller: _termController,
                        focusNode: _focusNode,
                        autofocus: widget.active,
                        backgroundOpacity: 0,
                        theme: _terminalTheme,
                        textStyle: const TerminalStyle(
                          fontSize: 13,
                          fontFamily: 'Menlo',
                          fontFamilyFallback: ['Consolas', 'Courier New', 'monospace'],
                        ),
                        padding: const EdgeInsets.all(10),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TerminalEmpty extends StatelessWidget {
  const _TerminalEmpty({
    required this.connected,
    required this.isTelnet,
    required this.onConnect,
  });

  final bool connected;
  final bool isTelnet;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final title = !connected
        ? '先连接路由器'
        : (isTelnet ? '终端需要 SSH' : '准备打开终端');
    final body = !connected
        ? '连接成功后将在此打开交互式命令行。'
        : (isTelnet
            ? '当前为 Telnet。请在连接设置中改为 SSH 后再打开终端。'
            : '正在等待会话…');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.terminal, size: 36, color: muted),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(body, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: muted, height: 1.4)),
            if (!connected || isTelnet) ...[
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: onConnect,
                child: Text(!connected ? '连接路由器' : '打开连接设置'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 深色终端配色，贴近运维控制台。
const _terminalTheme = TerminalTheme(
  cursor: Color(0xFFE6EDF3),
  selection: Color(0x66408AFF),
  foreground: Color(0xFFE6EDF3),
  background: Color(0xFF0B0E14),
  black: Color(0xFF0B0E14),
  red: Color(0xFFFF7B72),
  green: Color(0xFF3FB950),
  yellow: Color(0xFFD29922),
  blue: Color(0xFF58A6FF),
  magenta: Color(0xFFBC8CFF),
  cyan: Color(0xFF39C5CF),
  white: Color(0xFFE6EDF3),
  brightBlack: Color(0xFF6E7681),
  brightRed: Color(0xFFFFA198),
  brightGreen: Color(0xFF56D364),
  brightYellow: Color(0xFFE3B341),
  brightBlue: Color(0xFF79C0FF),
  brightMagenta: Color(0xFFD2A8FF),
  brightCyan: Color(0xFF56D4DD),
  brightWhite: Color(0xFFF0F6FC),
  searchHitBackground: Color(0xFFD29922),
  searchHitBackgroundCurrent: Color(0xFFFFA657),
  searchHitForeground: Color(0xFF0B0E14),
);
