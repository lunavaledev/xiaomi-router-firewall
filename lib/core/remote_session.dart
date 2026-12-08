/// 路由器远程会话：统一封装 SSH（dartssh2）与 Telnet（原生 Socket），
/// 提供命令执行、流式日志、交互式输入（Telnet 登录提示）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import 'ssh_algorithms.dart';

import '../models/models.dart';

typedef LogSink = void Function(String line);

/// 远程会话抽象。
///
/// 所有具体实现必须通过 [run] 入口；基类会将命令串行化，
/// 避免健康检查 / 1s 刷新 / 业务操作并发踩踏同一 socket。
abstract class RemoteSession {
  Future<void> _runChain = Future.value();

  Future<void> connect();

  /// 对外统一入口：串行排队后调用 [runUnlocked]。
  ///
  /// [silent] 为 true 时不写日志（用于 1s 自动刷新，避免刷屏与多余 rebuild）。
  Future<CommandResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 30),
    bool silent = false,
  }) {
    final done = Completer<CommandResult>();
    // catchError 保证单条失败不会卡死后续队列
    _runChain = _runChain.catchError((_) {}).then((_) async {
      try {
        done.complete(
            await runUnlocked(command, timeout: timeout, silent: silent));
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  /// 子类实现真正发送（不再做排队）。
  Future<CommandResult> runUnlocked(
    String command, {
    Duration timeout = const Duration(seconds: 30),
    bool silent = false,
  });

  Future<void> close();
  String get fingerprint;
  bool get isConnected;
}

String _sq(String s) => "'${s.replaceAll("'", "'\\''")}'";

/// SSH 实现。小米路由器一般为 dropbear，仅支持密码认证。
class SshRemoteSession extends RemoteSession {
  SshRemoteSession(this.profile, {this.log, this.onFingerprint});

  final ConnectionProfile profile;
  final LogSink? log;
  final void Function(String fp)? onFingerprint;

  SSHClient? _client;
  String _fingerprint = '';

  @override
  String get fingerprint => _fingerprint;

  @override
  bool get isConnected => _client != null && !_client!.isClosed;

  @override
  Future<void> connect() async {
    // 先用现代算法集协商；若对端是老旧 dropbear（仅 ssh-rsa 主机密钥），
    // 会在认证前被断开，此时自动回退到兼容算法集。
    Object? lastError;
    for (final attempt in const ['modern', 'legacy']) {
      try {
        await _connectWith(
          attempt == 'legacy' ? legacyAlgorithms : const SSHAlgorithms(),
        );
        return;
      } catch (e) {
        lastError = e;
        log?.call('[SSH] ${attempt == 'legacy' ? '兼容' : '标准'}算法协商失败：$e');
      }
    }
    throw Exception('SSH 连接失败：${profile.host}:${profile.port} — $lastError');
  }

  Future<void> _connectWith(SSHAlgorithms algorithms) async {
    late final SSHSocket socket;
    try {
      socket = await SSHSocket.connect(profile.host, profile.port,
              timeout: const Duration(seconds: 12))
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      throw Exception('网络不可达 ${profile.host}:${profile.port} — $e');
    }

    final client = SSHClient(
      socket,
      username: profile.username,
      onPasswordRequest: () => profile.password,
      algorithms: algorithms,
      onVerifyHostKey: (type, fpBytes) {
        // 指纹为 SHA256 摘要的原始字节，转 base64 后与已记录值比较
        final fp = base64.encode(fpBytes);
        _fingerprint = fp;
        onFingerprint?.call(fp);
        final saved = profile.hostFingerprint;
        if (saved == null || saved.isEmpty) {
          log?.call('[SSH] 首次连接，记录主机指纹 $type SHA256:$fp');
          return true;
        }
        final ok = saved == fp;
        if (!ok) {
          log?.call('[SSH] ⚠ 主机指纹变化（可能存在中间人风险）：已记录 $saved，当前 $fp');
        }
        return ok;
      },
      keepAliveInterval: const Duration(seconds: 15),
    );

    try {
      await client.authenticated.timeout(const Duration(seconds: 20));
    } catch (e) {
      client.close();
      throw Exception('认证失败：请检查用户名与密码（$e）');
    }
    _client = client;
    log?.call('[SSH] 已登录 ${profile.username}@${profile.host}');
  }

  @override
  Future<CommandResult> runUnlocked(
    String command, {
    Duration timeout = const Duration(seconds: 30),
    bool silent = false,
  }) async {
    final client = _client;
    if (client == null || client.isClosed) throw Exception('SSH 会话未建立');
    // 使用 sh -c 保证重定向、&& 等语法生效，并统一错误输出
    final session = await client.execute('sh -c ${_sq(command)}');
    final out = StringBuffer();
    final err = StringBuffer();
    final Future<void> outDone = session.stdout
        .cast<List<int>>()
        .transform(utf8.decoder)
        .forEach(out.write);
    final Future<void> errDone = session.stderr
        .cast<List<int>>()
        .transform(utf8.decoder)
        .forEach(err.write);

    int? code;
    try {
      await Future.wait<void>([outDone, errDone, session.done]).timeout(timeout);
      code = session.exitCode;
    } on TimeoutException {
      session.close();
      return CommandResult(
        command: command,
        stdout: out.toString(),
        stderr: '${err.toString()}\n[超时]',
        exitCode: 124,
      );
    }

    final r = CommandResult(
      command: command,
      stdout: out.toString(),
      stderr: err.toString(),
      exitCode: code,
    );
    if (!silent) {
      log?.call('[SSH] \$ $command');
      if (r.combined.isNotEmpty) log?.call(r.combined);
    }
    return r;
  }

  /// 打开交互式 PTY shell（供终端页使用；与 [run] 分通道，互不阻塞）。
  Future<SSHSession> openShell({
    int cols = 80,
    int rows = 24,
  }) async {
    final client = _client;
    if (client == null || client.isClosed) {
      throw Exception('SSH 会话未建立');
    }
    return client.shell(
      pty: SSHPtyConfig(
        type: 'xterm-256color',
        width: cols,
        height: rows,
      ),
    );
  }

  @override
  Future<void> close() async {
    try {
      _client?.close();
    } catch (_) {}
    _client = null;
  }
}

/// Telnet 实现：小米路由器开启 Telnet 调试后使用 root / 密码登录。
class TelnetRemoteSession extends RemoteSession {
  TelnetRemoteSession(this.profile, {this.log});

  final ConnectionProfile profile;
  final LogSink? log;

  Socket? _socket;
  final _buffer = StringBuffer();
  final _dataController = StreamController<String>.broadcast();
  StreamSubscription<Uint8List>? _sub;

  bool _loggedIn = false;

  @override
  String get fingerprint => 'telnet';

  @override
  bool get isConnected => _socket != null && _loggedIn;

  @override
  Future<void> connect() async {
    late final Socket socket;
    try {
      socket = await Socket.connect(profile.host, profile.port,
          timeout: const Duration(seconds: 12));
    } catch (e) {
      throw Exception('Telnet 连接失败：${profile.host}:${profile.port} — $e');
    }
    _socket = socket;
    socket.setOption(SocketOption.tcpNoDelay, true);

    _sub = socket.listen((data) {
      // 剥离 IAC 协商字节
      final clean = _stripIac(data, socket);
      final text = _decodeTelnet(clean);
      _buffer.write(text);
      _dataController.add(text);
    }, onError: (Object e) {
      log?.call('[Telnet] 连接异常：$e');
    }, onDone: () {
      log?.call('[Telnet] 连接已关闭');
    });

    await _waitFor(RegExp(r'login:|username:|Login:', caseSensitive: false),
        const Duration(seconds: 12));
    _send(profile.username);

    // 部分固件不显示 password 提示（直接接受密码），因此不能阻塞等待提示，
    // 否则会超时导致登录失败。这里采用「短等待 + 兜底直接发送」的策略。
    await _waitFor(RegExp(r'[Pp]assword:'), const Duration(seconds: 3));
    _send(profile.password);

    // 等待提示符出现；成功标志是 shell 提示符或错误提示
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    var success = false;
    while (DateTime.now().isBefore(deadline)) {
      final text = _buffer.toString();
      if (RegExp(r'incorrect|denied|failed|失败|Invalid', caseSensitive: false).hasMatch(text)) {
        break;
      }
      if (RegExp(r'[#\$]\s*\$').hasMatch(text.trimRight()) ||
          RegExp(r'root@[\w:-]+\s*[#\$]').hasMatch(text)) {
        success = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    if (!success) {
      final tail = _buffer.toString();
      if (RegExp(r'incorrect|denied|failed|失败|Invalid', caseSensitive: false).hasMatch(tail)) {
        throw Exception('Telnet 认证失败：请检查用户名与密码');
      }
      throw Exception('Telnet 登录超时：未收到 shell 提示符');
    }
    _loggedIn = true;
    _buffer.clear();
    log?.call('[Telnet] 已登录 ${profile.username}@${profile.host}');
  }

  /// 小米路由器登录提示为 GBK 编码的中文，UTF-8 解码会产生乱码。
  /// 此处采用「优先 UTF-8，失败则按 Latin-1 保留字节」的策略：
  /// ASCII 部分（login:/Password:/# 提示符）始终可正确匹配。
  String _decodeTelnet(List<int> data) {
    try {
      return const Utf8Decoder(allowMalformed: true).convert(data);
    } catch (_) {
      return String.fromCharCodes(data);
    }
  }

  List<int> _stripIac(List<int> data, Socket socket) {
    final out = <int>[];
    for (var i = 0; i < data.length; i++) {
      final b = data[i];
      if (b != 255) {
        out.add(b);
        continue;
      }
      if (i + 1 >= data.length) break;
      final cmd = data[i + 1];
      if (cmd == 255) {
        out.add(255);
        i += 1;
      } else if (cmd == 251 || cmd == 252) {
        // WILL / WONT — 拒绝
        if (i + 2 < data.length) {
          socket.add([255, 254, data[i + 2]]);
          i += 2;
        } else {
          i += 1;
        }
      } else if (cmd == 253 || cmd == 254) {
        // DO / DONT — 拒绝
        if (i + 2 < data.length) {
          socket.add([255, 252, data[i + 2]]);
          i += 2;
        } else {
          i += 1;
        }
      } else {
        i += 1;
      }
    }
    return out;
  }

  void _send(String line) {
    final s = _socket;
    if (s == null) return;
    s.add(utf8.encode('$line\r\n'));
  }

  Future<Match?> _waitFor(RegExp re, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final m = re.firstMatch(_buffer.toString());
      if (m != null) return m;
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return null;
  }

  @override
  Future<CommandResult> runUnlocked(
    String command, {
    Duration timeout = const Duration(seconds: 30),
    bool silent = false,
  }) async {
    if (!isConnected) throw Exception('Telnet 会话未建立');

    final marker = '__WB_${DateTime.now().microsecondsSinceEpoch}__';
    _buffer.clear();
    // 执行命令后打印退出码 + 结束标记，便于从交互式 shell 截取输出
    _send('$command; echo $marker:\$?');

    final re = RegExp('${RegExp.escape(marker)}:(\\d+)');
    final match = await _waitFor(re, timeout);
    final raw = _buffer.toString();
    if (match == null) {
      return CommandResult(
        command: command,
        stdout: raw,
        stderr: '[超时]',
        exitCode: 124,
      );
    }

    final markerIdx = raw.indexOf(marker);
    var out = markerIdx >= 0 ? raw.substring(0, markerIdx) : raw;
    // 去掉命令回显（包括 Telnet 长命令折行回显）
    out = stripTelnetEcho(out, command, marker);
    // 去掉末尾可能残留的提示符
    final lines = out.split(RegExp(r'\r?\n'));
    while (lines.isNotEmpty && RegExp(r'^[#\$]\s*$').hasMatch(lines.last.trim())) {
      lines.removeLast();
    }
    out = lines.join('\n').trimRight();

    final code = int.tryParse(match.group(1) ?? '');
    _buffer.clear();

    final r = CommandResult(
      command: command,
      stdout: out,
      stderr: '',
      exitCode: code,
    );
    if (!silent) {
      log?.call('[Telnet] \$ $command');
      if (r.combined.isNotEmpty) log?.call(r.combined);
    }
    return r;
  }

  @override
  Future<void> close() async {
    try {
      if (_loggedIn) _send('exit');
    } catch (_) {}
    try {
      await _sub?.cancel();
    } catch (_) {}
    _sub = null;
    try {
      await _socket?.close();
    } catch (_) {}
    _socket = null;
    _loggedIn = false;
    _buffer.clear();
  }
}

/// 去掉 Telnet 命令回显，包括终端自动折行产生的碎片行。
///
/// 小米 BusyBox ash 在窄终端里会把长命令折成多行回显，例如：
/// `cat /tmp/sysinfo/mo` + `del 2>/dev/null; ...`
/// 旧逻辑只剥第一行，折行碎片会被当成真实输出。
String stripTelnetEcho(String output, String command, [String? marker]) {
  final lines = output.split(RegExp(r'\r?\n'));
  if (lines.isEmpty) return '';

  final cmdCompact = command.replaceAll(RegExp(r'\s+'), '');
  final echoTokens = <String>{
    for (final t in RegExp(r'[A-Za-z0-9_./-]{4,}').allMatches(command))
      t.group(0)!.toLowerCase(),
  };

  bool looksLikeEcho(String line) {
    final t = line.trim();
    if (t.isEmpty) return false;
    final compact = t.replaceAll(RegExp(r'\s+'), '');
    if (compact.isEmpty) return false;
    if (cmdCompact.contains(compact) || compact.contains(cmdCompact)) return true;
    // 重定向 / 命令碎片（Telnet 折行典型：del 2>/dev/null;）
    if (t.contains('2>/dev/null') || t.contains('>/dev/null')) return true;
    if (RegExp(r'\b(cat|uci|printf|echo|tr|sed|grep)\b').hasMatch(t)) return true;
    // 折行碎片：短行且大部分 token 都来自命令本身
    if (t.length <= 64) {
      final parts = RegExp(r'[A-Za-z0-9_./-]{3,}')
          .allMatches(t)
          .map((m) => m.group(0)!.toLowerCase())
          .toList();
      if (parts.isNotEmpty) {
        final hit = parts.where(echoTokens.contains).length;
        if (hit == parts.length || hit >= (parts.length + 1) ~/ 2) return true;
      }
    }
    // 残留的 echo 结束标记行
    if (marker != null && t.contains(marker)) return true;
    if (t.startsWith('echo __WB_') || RegExp(r'^__WB_\d+__:').hasMatch(t)) return true;
    return false;
  }

  // 从开头连续剥掉回显行
  var i = 0;
  while (i < lines.length && looksLikeEcho(lines[i])) {
    i++;
  }
  // 若第一行因提示符前缀而未命中，再做一次「前缀 + 命令」匹配
  if (i == 0 && lines.isNotEmpty) {
    final first = lines.first.trim();
    final withoutPrompt = first.replaceFirst(RegExp(r'^[^#\$]*[#\$]\s*'), '');
    if (withoutPrompt != first && looksLikeEcho(withoutPrompt)) {
      i = 1;
      while (i < lines.length && looksLikeEcho(lines[i])) {
        i++;
      }
    }
  }

  final kept = <String>[];
  for (var j = i; j < lines.length; j++) {
    final line = lines[j];
    if (looksLikeEcho(line)) continue;
    kept.add(line);
  }
  return kept.join('\n').trimRight();
}

RemoteSession createSession(
  ConnectionProfile profile, {
  LogSink? log,
  void Function(String fp)? onFingerprint,
}) {
  if (profile.transport == Transport.telnet) {
    return TelnetRemoteSession(profile, log: log);
  }
  return SshRemoteSession(profile, log: log, onFingerprint: onFingerprint);
}
