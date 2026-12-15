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

/// 域名匹配方式：非精准（含子域）/ 精准（仅本域名）。
enum DomainMatchMode {
  /// 非精准：父域规则可覆盖其子域（DNS 子串 / HTTP `.domain` / HTTPS SNI 子串）。
  loose,

  /// 精准：尽量只匹配该完整域名（HTTP Host+CR、HTTPS SNI 长度前缀、DNS QNAME 窗口）。
  exact,
}

extension DomainMatchModeLabel on DomainMatchMode {
  String get key => this == DomainMatchMode.exact ? 'exact' : 'loose';
  String get label => this == DomainMatchMode.exact ? '精准' : '含子域';
  static DomainMatchMode fromKey(String? v) =>
      v == 'exact' ? DomainMatchMode.exact : DomainMatchMode.loose;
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
    this.matchMode = DomainMatchMode.loose,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String domain;
  String note;
  bool enabled;
  bool blockDns;
  bool blockHttp;
  bool blockHttps;
  DomainMatchMode matchMode;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'domain': domain,
        'note': note,
        'enabled': enabled,
        'blockDns': blockDns,
        'blockHttp': blockHttp,
        'blockHttps': blockHttps,
        'matchMode': matchMode.key,
        'createdAt': createdAt.toIso8601String(),
      };

  factory DomainBlock.fromJson(Map<String, dynamic> j) => DomainBlock(
        domain: j['domain'] as String,
        note: j['note'] as String? ?? '',
        enabled: j['enabled'] as bool? ?? true,
        blockDns: j['blockDns'] as bool? ?? true,
        blockHttp: j['blockHttp'] as bool? ?? true,
        blockHttps: j['blockHttps'] as bool? ?? true,
        matchMode: DomainMatchModeLabel.fromKey(j['matchMode'] as String?),
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
      );

  DomainBlock copyWith({
    String? domain,
    String? note,
    bool? enabled,
    bool? blockDns,
    bool? blockHttp,
    bool? blockHttps,
    DomainMatchMode? matchMode,
    DateTime? createdAt,
  }) =>
      DomainBlock(
        domain: domain ?? this.domain,
        note: note ?? this.note,
        enabled: enabled ?? this.enabled,
        blockDns: blockDns ?? this.blockDns,
        blockHttp: blockHttp ?? this.blockHttp,
        blockHttps: blockHttps ?? this.blockHttps,
        matchMode: matchMode ?? this.matchMode,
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
    this.chains = const [],
    this.uptimeSeconds = 0,
    this.serialNumber = '',
    this.wanIface = '',
    this.wanIp = '',
    this.wanRxBytes = 0,
    this.wanTxBytes = 0,
    this.hitLogText = '',
  });

  final String host;
  final Transport transport;
  final DateTime takenAt;
  final String kernel;
  final String model;
  final List<LiveRule> rules;

  /// iptables 中出现的全部链名（含空链，如 macfilter_wan）。
  final List<String> chains;
  final String firewallUser;
  final String arpTable;
  final String interfaces;

  /// 路由器开机时长（秒），来自 `/proc/uptime`。
  final int uptimeSeconds;

  /// 设备序列号 SN（全量快照采集）。
  final String serialNumber;

  /// WAN 口名称（如 eth1 / pppoe-wan）。
  final String wanIface;

  /// WAN 口 IPv4（默认路由 src）。
  final String wanIp;

  /// WAN 口累计接收字节（下行）。
  final int wanRxBytes;

  /// WAN 口累计发送字节（上行）。
  final int wanTxBytes;

  /// 本轮拉取的 `XRF:` 内核命中日志原文（logread/dmesg）。
  final String hitLogText;

  Snapshot copyWith({
    String? host,
    Transport? transport,
    DateTime? takenAt,
    String? kernel,
    String? model,
    List<LiveRule>? rules,
    List<String>? chains,
    String? firewallUser,
    String? arpTable,
    String? interfaces,
    int? uptimeSeconds,
    String? serialNumber,
    String? wanIface,
    String? wanIp,
    int? wanRxBytes,
    int? wanTxBytes,
    String? hitLogText,
  }) =>
      Snapshot(
        host: host ?? this.host,
        transport: transport ?? this.transport,
        takenAt: takenAt ?? this.takenAt,
        kernel: kernel ?? this.kernel,
        model: model ?? this.model,
        rules: rules ?? this.rules,
        chains: chains ?? this.chains,
        firewallUser: firewallUser ?? this.firewallUser,
        arpTable: arpTable ?? this.arpTable,
        interfaces: interfaces ?? this.interfaces,
        uptimeSeconds: uptimeSeconds ?? this.uptimeSeconds,
        serialNumber: serialNumber ?? this.serialNumber,
        wanIface: wanIface ?? this.wanIface,
        wanIp: wanIp ?? this.wanIp,
        wanRxBytes: wanRxBytes ?? this.wanRxBytes,
        wanTxBytes: wanTxBytes ?? this.wanTxBytes,
        hitLogText: hitLogText ?? this.hitLogText,
      );

  /// 该 IP 是否已在 FORWARD 链被 DROP（源或目的任一方向命中即视为已封禁）。
  bool forwardBlocked(String ip) => rules.any((r) =>
      r.chain == 'FORWARD' &&
      r.target == 'DROP' &&
      (_matchIp(r.source, ip) || _matchIp(r.destination, ip)));

  /// 是否已有命中 LOG（供 SRC/DST 日志）；源或目的任一方向即可。
  bool forwardHitLogPresent(String ip) => rules.any((r) =>
      r.chain == 'FORWARD' &&
      r.target == 'LOG' &&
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

  /// 命中日志用：该 IP 各方向 FORWARD DROP 的当前包数（源 / 目的分开）。
  ///
  /// 返回 `(key, rule, packets)`；[key] 形如 `ip|src` / `ip|dst` / `ip|both`。
  List<({String key, String rule, int packets})> hitRuleCounters(String ip) {
    var srcPkts = 0;
    var dstPkts = 0;
    var bothPkts = 0;
    var hasSrc = false;
    var hasDst = false;
    var hasBoth = false;
    for (final r in rules) {
      if (r.chain != 'FORWARD' || r.target != 'DROP') continue;
      final asSrc = _matchIp(r.source, ip);
      final asDst = _matchIp(r.destination, ip);
      if (!asSrc && !asDst) continue;
      if (asSrc && asDst) {
        hasBoth = true;
        bothPkts += r.packets;
      } else if (asSrc) {
        hasSrc = true;
        srcPkts += r.packets;
      } else {
        hasDst = true;
        dstPkts += r.packets;
      }
    }
    final out = <({String key, String rule, int packets})>[];
    if (hasSrc) out.add((key: '$ip|src', rule: '源', packets: srcPkts));
    if (hasDst) out.add((key: '$ip|dst', rule: '目的', packets: dstPkts));
    if (hasBoth) {
      out.add((key: '$ip|both', rule: '源+目的', packets: bothPkts));
    }
    return out;
  }

  /// 匹配方向人话摘要（当前存在的规则，非本轮差分），如 `源 · 目的`。
  String hitRuleSummary(String ip) =>
      hitRuleCounters(ip).map((e) => e.rule).join(' · ');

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

/// ARP / 邻居表分区（按网口与状态）。
enum ArpZone {
  /// 局域网网口，且非失效。
  lan,

  /// WAN / 上行网口。
  wan,

  /// FAILED / INCOMPLETE / NOARP / MAC 全 0。
  failed,

  /// 未能归入以上三类。
  other,
}

extension ArpZoneLabel on ArpZone {
  String get label => switch (this) {
        ArpZone.lan => '局域网',
        ArpZone.wan => 'WAN 侧',
        ArpZone.failed => '失效残留',
        ArpZone.other => '其他',
      };
}

/// 一条 ARP / 邻居表记录。
class ArpNeighbor {
  ArpNeighbor({
    required this.ip,
    required this.iface,
    required this.mac,
    required this.state,
    required this.zone,
    required this.raw,
  });

  final String ip;
  final String iface;
  final String mac;
  final String state;
  final ArpZone zone;
  final String raw;

  bool get isOnline =>
      zone != ArpZone.failed &&
      state.toUpperCase() != 'FAILED' &&
      state.toUpperCase() != 'INCOMPLETE' &&
      state.toUpperCase() != 'NOARP';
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

/// 一条连接跟踪记录（来自 /proc/net/nf_conntrack）。
class ConntrackEntry {
  ConntrackEntry({
    required this.l3Proto,
    required this.protocol,
    required this.timeout,
    required this.state,
    required this.src,
    required this.dst,
    required this.sport,
    required this.dport,
    required this.packetsOrig,
    required this.bytesOrig,
    required this.replySrc,
    required this.replyDst,
    required this.replySport,
    required this.replyDport,
    required this.packetsReply,
    required this.bytesReply,
    required this.assured,
    required this.unreplied,
    required this.mark,
    required this.raw,
  });

  final String l3Proto;
  final String protocol;
  final int timeout;
  final String state;
  final String src;
  final String dst;
  final int sport;
  final int dport;
  final int packetsOrig;
  final int bytesOrig;
  final String replySrc;
  final String replyDst;
  final int replySport;
  final int replyDport;
  final int packetsReply;
  final int bytesReply;
  final bool assured;
  final bool unreplied;
  final int mark;
  final String raw;

  int get packetsTotal => packetsOrig + packetsReply;
  int get bytesTotal => bytesOrig + bytesReply;

  String get endpointLabel {
    final left = sport > 0 ? '$src:$sport' : src;
    final right = dport > 0 ? '$dst:$dport' : dst;
    return '$left → $right';
  }

  String get idKey =>
      '$l3Proto|$protocol|$src|$sport|$dst|$dport|$replySrc|$replySport|$replyDst|$replyDport';

  bool involvesIp(String ip) {
    final t = ip.trim();
    if (t.isEmpty) return false;
    return src == t || dst == t || replySrc == t || replyDst == t;
  }
}

/// 连接跟踪快照。
class ConntrackSnapshot {
  ConntrackSnapshot({
    required this.takenAt,
    required this.entries,
    required this.count,
    required this.max,
  });

  final DateTime takenAt;
  final List<ConntrackEntry> entries;
  final int count;
  final int max;
}

/// 连接统计摘要。
class ConntrackStats {
  ConntrackStats({
    required this.total,
    required this.max,
    required this.tcp,
    required this.udp,
    required this.icmp,
    required this.other,
    required this.ipv4,
    required this.ipv6,
    required this.topSources,
    required this.topDestinations,
    required this.byState,
  });

  final int total;
  final int max;
  final int tcp;
  final int udp;
  final int icmp;
  final int other;
  final int ipv4;
  final int ipv6;
  final List<MapEntry<String, int>> topSources;
  final List<MapEntry<String, int>> topDestinations;
  final List<MapEntry<String, int>> byState;

  double get usageRatio => max > 0 ? total / max : 0;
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
