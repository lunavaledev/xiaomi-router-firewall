/// 数据模型定义。
library;

import 'dart:convert';

/// 路由器开机时长，例如 `开机 2天 3时 15分`。
String formatUptime(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final d = s ~/ 86400;
  final h = (s % 86400) ~/ 3600;
  final m = (s % 3600) ~/ 60;
  if (d > 0) return '开机 $d天 $h时 $m分';
  if (h > 0) return '开机 $h时 $m分';
  return '开机 $m分';
}

/// 连接协议。
enum Transport { ssh, telnet }

extension TransportLabel on Transport {
  String get label => this == Transport.ssh ? 'SSH' : 'Telnet';
  String get key => this == Transport.ssh ? 'ssh' : 'telnet';
  static Transport fromKey(String? v) =>
      v == 'telnet' ? Transport.telnet : Transport.ssh;
}

/// 路由器连接配置（含凭据，仅保存在本地）。
class ConnectionProfile {
  ConnectionProfile({
    required this.host,
    required this.port,
    required this.username,
    required this.password,
    required this.transport,
    this.hostFingerprint,
    this.autoDetectGateway = true,
  });

  String host;
  int port;
  String username;
  String password;
  Transport transport;
  String? hostFingerprint;
  bool autoDetectGateway;

  Map<String, dynamic> toJson() => {
        'host': host,
        'port': port,
        'username': username,
        'password': password,
        'transport': transport.key,
        'hostFingerprint': hostFingerprint,
        'autoDetectGateway': autoDetectGateway,
      };

  factory ConnectionProfile.fromJson(Map<String, dynamic> j) => ConnectionProfile(
        host: j['host'] as String? ?? '',
        port: (j['port'] as num?)?.toInt() ?? 22,
        username: j['username'] as String? ?? 'root',
        password: j['password'] as String? ?? '',
        transport: TransportLabel.fromKey(j['transport'] as String?),
        hostFingerprint: j['hostFingerprint'] as String?,
        autoDetectGateway: j['autoDetectGateway'] as bool? ?? true,
      );
}

/// 封禁目标。
class BlockTarget {
  BlockTarget({
    required this.ip,
    this.note = '',
    this.mac = '',
    this.blockInput = false,
    this.enabled = true,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String ip;
  String note;

  /// 可选：绑定的 MAC 地址，用于链路层（ebtables）隔离，防止换 IP 绕过。
  String mac;

  /// 已废弃：不再提供「本机入站 INPUT」选项，始终为 false。
  bool blockInput;
  bool enabled;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'note': note,
        'mac': mac,
        'blockInput': blockInput,
        'enabled': enabled,
        'createdAt': createdAt.toIso8601String(),
      };

  factory BlockTarget.fromJson(Map<String, dynamic> j) => BlockTarget(
        ip: j['ip'] as String,
        note: j['note'] as String? ?? '',
        mac: j['mac'] as String? ?? '',
        blockInput: false,
        enabled: j['enabled'] as bool? ?? true,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
      );
}

/// 域名 string 拦截目标（DNS / HTTP Host / HTTPS SNI）。
class DomainBlock {
  DomainBlock({
    required this.domain,
    this.note = '',
    this.enabled = true,
    this.blockDns = true,
    this.blockHttp = true,
    this.blockHttps = true,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String domain;
  String note;
  bool enabled;
  bool blockDns;
  bool blockHttp;
  bool blockHttps;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'domain': domain,
        'note': note,
        'enabled': enabled,
        'blockDns': blockDns,
        'blockHttp': blockHttp,
        'blockHttps': blockHttps,
        'createdAt': createdAt.toIso8601String(),
      };

  factory DomainBlock.fromJson(Map<String, dynamic> j) => DomainBlock(
        domain: j['domain'] as String,
        note: j['note'] as String? ?? '',
        enabled: j['enabled'] as bool? ?? true,
        blockDns: j['blockDns'] as bool? ?? true,
        blockHttp: j['blockHttp'] as bool? ?? true,
        blockHttps: j['blockHttps'] as bool? ?? true,
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
      );

  DomainBlock copyWith({
    String? domain,
    String? note,
    bool? enabled,
    bool? blockDns,
    bool? blockHttp,
    bool? blockHttps,
    DateTime? createdAt,
  }) =>
      DomainBlock(
        domain: domain ?? this.domain,
        note: note ?? this.note,
        enabled: enabled ?? this.enabled,
        blockDns: blockDns ?? this.blockDns,
        blockHttp: blockHttp ?? this.blockHttp,
        blockHttps: blockHttps ?? this.blockHttps,
        createdAt: createdAt ?? this.createdAt,
      );
}

/// 命令执行结果。
class CommandResult {
  CommandResult({
    required this.command,
    required this.stdout,
    required this.stderr,
    required this.exitCode,
  });

  final String command;
  final String stdout;
  final String stderr;
  final int? exitCode;

  bool get ok => exitCode == null || exitCode == 0;

  String get combined => [stdout, stderr].where((s) => s.trim().isNotEmpty).join('\n').trim();

  @override
  String toString() => combined;
}

/// 路由器上一条已生效的规则。
class LiveRule {
  LiveRule({
    required this.chain,
    required this.lineNumber,
    required this.target,
    required this.source,
    required this.destination,
    required this.packets,
    required this.bytes,
    required this.raw,
  });

  final String chain;
  final int lineNumber;
  final String target;
  final String source;
  final String destination;
  final int packets;
  final int bytes;
  final String raw;
}

/// 路由器实时快照。
class Snapshot {
  Snapshot({
    required this.host,
    required this.transport,
    required this.takenAt,
    required this.kernel,
    required this.model,
    required this.rules,
    required this.firewallUser,
    required this.arpTable,
    required this.interfaces,
    this.uptimeSeconds = 0,
  });

  final String host;
  final Transport transport;
  final DateTime takenAt;
  final String kernel;
  final String model;
  final List<LiveRule> rules;
  final String firewallUser;
  final String arpTable;
  final String interfaces;

  /// 路由器开机时长（秒），来自 `/proc/uptime`。
  final int uptimeSeconds;

  Snapshot copyWith({
    String? host,
    Transport? transport,
    DateTime? takenAt,
    String? kernel,
    String? model,
    List<LiveRule>? rules,
    String? firewallUser,
    String? arpTable,
    String? interfaces,
    int? uptimeSeconds,
  }) =>
      Snapshot(
        host: host ?? this.host,
        transport: transport ?? this.transport,
        takenAt: takenAt ?? this.takenAt,
        kernel: kernel ?? this.kernel,
        model: model ?? this.model,
        rules: rules ?? this.rules,
        firewallUser: firewallUser ?? this.firewallUser,
        arpTable: arpTable ?? this.arpTable,
        interfaces: interfaces ?? this.interfaces,
        uptimeSeconds: uptimeSeconds ?? this.uptimeSeconds,
      );

  /// 该 IP 是否已在 FORWARD 链被 DROP（源或目的任一方向命中即视为已封禁）。
  bool forwardBlocked(String ip) => rules.any((r) =>
      r.chain == 'FORWARD' &&
      r.target == 'DROP' &&
      (_matchIp(r.source, ip) || _matchIp(r.destination, ip)));

  bool inputBlocked(String ip) =>
      rules.any((r) => r.chain == 'INPUT' && r.target == 'DROP' && _matchIp(r.source, ip));

  /// FORWARD 命中包数：双向 DROP 任一侧都计入，不含 INPUT（避免夸大）。
  int hitPackets(String ip) => rules
      .where((r) =>
          r.chain == 'FORWARD' &&
          r.target == 'DROP' &&
          (_matchIp(r.source, ip) || _matchIp(r.destination, ip)))
      .fold<int>(0, (s, r) => s + r.packets);

  /// 是否已写入持久化文件中「实际生效的规则行」（忽略注释行）。
  bool persisted(String ip) => firewallUser
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.startsWith('iptables') && !l.startsWith('#'))
      .any((l) => RegExp('(^|\\s)${RegExp.escape(ip)}(\\s|\$)').hasMatch(l));

  /// 备注标记是否写入 iptables comment（小米内核若支持 xt_comment）。
  bool remarked(String ip) => rules.any((r) => r.raw.contains(ip) && r.raw.contains('#'));

  static bool _matchIp(String src, String ip) {
    if (src == ip) return true;
    if (src.endsWith('/32') && src.substring(0, src.length - 3) == ip) return true;
    return false;
  }
}

/// 封禁项核查结论。
class AuditItem {
  AuditItem({
    required this.target,
    required this.lanForwardBlocked,
    required this.lanInputBlocked,
    required this.persistBlocked,
    required this.hitPackets,
    required this.issues,
  });

  final BlockTarget target;
  final bool lanForwardBlocked;
  final bool lanInputBlocked;
  final bool persistBlocked;
  final int hitPackets;
  final List<String> issues;

  bool get ok => issues.isEmpty;
}

/// 操作执行报告。
class OperationReport {
  OperationReport({
    required this.title,
    required this.ok,
    required this.steps,
    required this.message,
    this.snapshot,
    this.audit = const [],
  });

  final String title;
  final bool ok;
  final List<CommandResult> steps;
  final String message;
  final Snapshot? snapshot;
  final List<AuditItem> audit;

  String toPlainText() {
    final b = StringBuffer();
    b.writeln('== $title ==');
    b.writeln(ok ? '结果: 成功' : '结果: 失败');
    b.writeln('说明: $message');
    if (audit.isNotEmpty) {
      b.writeln('\n-- 核查 --');
      for (final a in audit) {
        b.writeln(
            '${a.target.ip}  FORWARD=${a.lanForwardBlocked ? "DROP" : "无"}  '
            'INPUT=${a.lanInputBlocked ? "DROP" : "无"}  '
            '持久化=${a.persistBlocked ? "是" : "否"}  命中包=${a.hitPackets}');
        if (a.issues.isNotEmpty) b.writeln('   问题: ${a.issues.join("; ")}');
      }
    }
    b.writeln('\n-- 命令记录 --');
    for (final s in steps) {
      b.writeln('\$ ${s.command}');
      if (s.combined.isNotEmpty) b.writeln(s.combined);
      b.writeln('');
    }
    return b.toString();
  }
}

/// 本地保存的工作区数据。
class AppState {
  AppState({
    required this.profiles,
    required this.targets,
    List<DomainBlock>? domains,
  }) : domains = domains ?? [];

  List<ConnectionProfile> profiles;
  List<BlockTarget> targets;
  List<DomainBlock> domains;

  Map<String, dynamic> toJson() => {
        'profiles': profiles.map((e) => e.toJson()).toList(),
        'targets': targets.map((e) => e.toJson()).toList(),
        'domains': domains.map((e) => e.toJson()).toList(),
      };

  factory AppState.fromJson(Map<String, dynamic> j) => AppState(
        profiles: (j['profiles'] as List? ?? [])
            .map((e) => ConnectionProfile.fromJson(e as Map<String, dynamic>))
            .toList(),
        targets: (j['targets'] as List? ?? [])
            .map((e) => BlockTarget.fromJson(e as Map<String, dynamic>))
            .toList(),
        domains: (j['domains'] as List? ?? [])
            .map((e) => DomainBlock.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  static AppState empty() => AppState(profiles: [], targets: [], domains: []);

  String encode() => jsonEncode(toJson());
}
