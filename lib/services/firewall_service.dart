/// 小米路由器 iptables 封禁业务层。
///
/// 封禁语义（与已核查方案一致）：
///  - FORWARD 双向 DROP：`iptables -I FORWARD 1 -s <ip> -j DROP` 与 `-d <ip> -j DROP`
///    插入到 FORWARD 链首条，优先于 fw3 自动生成的转发链。
///  - INPUT -s DROP（可选）：阻断目标主动访问路由器本机服务（SSH/Web/管理口）。
///  - 持久化：写入 /etc/firewall.user。小米路由器 OpenWrt 的 /etc/init.d/firewall
///    在启动与 reload 时会执行该脚本，因此重启后规则仍然生效。
///  - 防换 IP：可选 ebtables 三层链路（MAC）过滤（需内核支持 ebtables）。
///
/// 规则 → 配置 → 重连恢复：
///  1. 客户端封禁列表（BlockTarget / DomainBlock）经 apply / syncPersistence
///     写成 `/etc/firewall.user` 中的 `xrf managed block`（配置侧真相）。
///  2. 运行时同时插入 iptables（现网规则）；firewall reload / 开机再执行配置块。
///  3. 换机或本机列表为空时，连接成功后从 firewall.user 受管块解析回填列表，
///     使「曾经配置过」的路由器能把数据带回客户端。
library;

import '../models/models.dart';
import '../core/remote_session.dart';
import 'domain_string_rules.dart';
import 'hit_packet_log.dart';
import 'iptables_rule_edit.dart';

class FirewallService {
  FirewallService(this.session, {this.marker = 'xrf'});

  final RemoteSession session;

  /// 持久化块的标记，便于幂等重写与卸载。
  final String marker;

  static const String firewallUserPath = '/etc/firewall.user';

  // ---------------------------------------------------------------- 查询

  /// 采集路由器实时快照。
  ///
  /// [light] 为 true 时只拉 iptables 规则与 firewall.user（供 1s 自动刷新），
  /// 其余字段置空，由调用方用上一份快照补全。
  /// 所有段合并为单次远程命令，显著降低 SSH/Telnet 往返。
  Future<Snapshot> snapshot({bool light = false, bool silent = false}) async {
    final cmd = light ? _lightSnapshotCmd() : _fullSnapshotCmd();
    final raw = await session.run(cmd, silent: silent, timeout: const Duration(seconds: 25));
    final parts = _splitMarked(raw.combined);

    final wan = parseWanStats(parts['WAN'] ?? '');

    final parsed = parseIptables(parts['RULES'] ?? '');

    final hitLogText = parts['HITLOG'] ?? '';

    if (light) {
      return Snapshot(
        host: '',
        transport: Transport.ssh,
        takenAt: DateTime.now(),
        kernel: '',
        model: '',
        rules: parsed.rules,
        chains: parsed.chains,
        firewallUser: parts['FWU'] ?? '',
        arpTable: '',
        interfaces: '',
        uptimeSeconds: parseUptime(parts['UPTIME'] ?? ''),
        serialNumber: '',
        wanIface: wan?.iface ?? '',
        wanIp: wan?.ip ?? '',
        wanRxBytes: wan?.rxBytes ?? 0,
        wanTxBytes: wan?.txBytes ?? 0,
        hitLogText: hitLogText,
      );
    }

    return Snapshot(
      host: '',
      transport: Transport.ssh,
      takenAt: DateTime.now(),
      kernel: (parts['KERNEL'] ?? '').trim(),
      model: _formatModel(parts['MODEL'] ?? ''),
      rules: parsed.rules,
      chains: parsed.chains,
      firewallUser: parts['FWU'] ?? '',
      arpTable: (parts['ARP'] ?? '').trim(),
      interfaces: (parts['IFACE'] ?? '').trim(),
      uptimeSeconds: parseUptime(parts['UPTIME'] ?? ''),
      serialNumber: _formatSerial(parts['SN'] ?? ''),
      wanIface: wan?.iface ?? '',
      wanIp: wan?.ip ?? '',
      wanRxBytes: wan?.rxBytes ?? 0,
      wanTxBytes: wan?.txBytes ?? 0,
      hitLogText: hitLogText,
    );
  }

  /// 拉取带 XRF: 前缀的内核命中日志（logread 优先，否则 dmesg）。
  static String hitPacketLogCmd() =>
      'echo __WB_HITLOG__; '
      "(logread 2>/dev/null || dmesg 2>/dev/null) | "
      "grep -F '$kHitLogPrefix' | tail -n 120; ";

  /// 轻量刷新：规则计数 + uptime + WAN 字节计数 + 命中 LOG。
  String _lightSnapshotCmd() =>
      'echo __WB_UPTIME__; cat /proc/uptime 2>/dev/null; '
      'echo __WB_WAN__; ip route get 1.1.1.1 2>/dev/null; echo ---NETDEV---; cat /proc/net/dev 2>/dev/null; '
      'echo __WB_RULES__; iptables -L -n -v -x --line-numbers 2>/dev/null; '
      '${hitPacketLogCmd()}'
      'echo __WB_END__';

  String _fullSnapshotCmd() =>
      'echo __WB_UPTIME__; cat /proc/uptime 2>/dev/null; '
      'echo __WB_KERNEL__; uname -a; cat /proc/version 2>/dev/null | head -1; '
      'echo __WB_MODEL__; '
      r"cat /proc/sys/kernel/hostname;"
      r"cat /tmp/sysinfo/model;"
      r"tr -d '\000' </proc/device-tree/model;"
      r"uci -q get misc.hardware.model; "
      'echo __WB_SN__; '
      r"(nvram get sn 2>/dev/null; nvram get SN 2>/dev/null; cat /proc/xiaoqiang/sn 2>/dev/null; uci -q get xiaoqiang.common.SN) | awk 'NF{print; exit}'; "
      'echo __WB_RULES__; iptables -L -n -v -x --line-numbers 2>/dev/null; '
      'echo __WB_FWU__; cat $firewallUserPath 2>/dev/null; '
      'echo __WB_ARP__; ip neigh 2>/dev/null || cat /proc/net/arp 2>/dev/null; '
      'echo __WB_IFACE__; ip -4 addr 2>/dev/null | grep -E "inet |^[0-9]+:" || ifconfig 2>/dev/null; '
      'echo __WB_WAN__; ip route get 1.1.1.1 2>/dev/null; echo ---NETDEV---; cat /proc/net/dev 2>/dev/null; '
      '${hitPacketLogCmd()}'
      'echo __WB_END__';

  /// 从默认路由 + `/proc/net/dev` 解析 WAN 口累计收发字节与源 IP。
  static ({String iface, String ip, int rxBytes, int txBytes})? parseWanStats(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final routeLine = RegExp(r'\bdev\s+(\S+)').firstMatch(text);
    var iface = routeLine?.group(1)?.trim() ?? '';
    final ip = RegExp(r'\bsrc\s+(\d+\.\d+\.\d+\.\d+)').firstMatch(text)?.group(1)?.trim() ?? '';
    final lines = text.split(RegExp(r'\r?\n'));
    if (iface.isEmpty) {
      for (final c in const ['pppoe-wan', 'eth1', 'wan', 'eth0.2', 'eth0.1']) {
        final hit = lines.any((l) => l.trimLeft().startsWith('$c:'));
        if (hit) {
          iface = c;
          break;
        }
      }
    }
    if (iface.isEmpty) return null;

    String? counters;
    for (final line in lines) {
      final trimmed = line.trimLeft();
      if (!trimmed.startsWith('$iface:')) continue;
      counters = trimmed.substring(iface.length + 1).trim();
      break;
    }
    if (counters == null || counters.isEmpty) return null;
    final fields = counters.split(RegExp(r'\s+'));
    if (fields.length < 9) return null;
    final rx = int.tryParse(fields[0]);
    final tx = int.tryParse(fields[8]);
    if (rx == null || tx == null || rx < 0 || tx < 0) return null;
    return (iface: iface, ip: ip, rxBytes: rx, txBytes: tx);
  }

  /// 统计局域网在线设备数（邻居表中非 FAILED/INCOMPLETE/NOARP）。
  static int countOnlineDevices(String arpTable) {
    final seen = <String>{};
    for (final n in parseArpNeighbors(arpTable)) {
      if (!n.isOnline) continue;
      if (n.zone == ArpZone.wan) continue;
      seen.add(n.ip);
    }
    return seen.length;
  }

  /// 解析 `ip neigh` 或 `/proc/net/arp`，并按网口/状态分区。
  static List<ArpNeighbor> parseArpNeighbors(String arpTable) {
    final out = <ArpNeighbor>[];
    for (final raw in arpTable.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final low = line.toLowerCase();
      if (low.startsWith('ip ') || low.startsWith('ip	')) continue;

      final ip = RegExp(r'(\d+\.\d+\.\d+\.\d+)').firstMatch(line)?.group(1);
      if (ip == null || ip.endsWith('.255') || ip.endsWith('.0')) continue;

      String iface = '';
      String mac = '';
      String state = '';

      // `ip neigh`: 192.168.31.2 dev br-lan lladdr aa:bb:cc:dd:ee:01 REACHABLE
      final neighDev = RegExp(r'\bdev\s+(\S+)', caseSensitive: false).firstMatch(line);
      if (neighDev != null) {
        iface = neighDev.group(1) ?? '';
        final ll = RegExp(
          r'\blladdr\s+(([0-9a-f]{2}:){5}[0-9a-f]{2})',
          caseSensitive: false,
        ).firstMatch(line);
        mac = (ll?.group(1) ?? '').toLowerCase();
        final st = RegExp(
          r'\b(REACHABLE|STALE|DELAY|PROBE|FAILED|INCOMPLETE|PERMANENT|NOARP|NONE)\b',
          caseSensitive: false,
        ).firstMatch(line);
        state = (st?.group(1) ?? '').toUpperCase();
      } else {
        // `/proc/net/arp`: IP HW type Flags HW address Mask Device
        final parts = line.split(RegExp(r'\s+'));
        if (parts.length >= 6) {
          final flags = parts[2].toLowerCase();
          mac = parts[3].toLowerCase();
          iface = parts[5];
          if (flags == '0x0') {
            state = 'INCOMPLETE';
          } else if (flags.contains('0x2') || flags.contains('0x6')) {
            state = 'REACHABLE';
          } else {
            state = flags;
          }
        } else {
          continue;
        }
      }

      final zeroMac = mac.isEmpty ||
          mac == '00:00:00:00:00:00' ||
          mac == '(incomplete)' ||
          mac == '*';
      final failed = state == 'FAILED' ||
          state == 'INCOMPLETE' ||
          state == 'NOARP' ||
          state == 'NONE' ||
          zeroMac;

      final zone = failed
          ? ArpZone.failed
          : (_isWanIface(iface)
              ? ArpZone.wan
              : (_isLanIface(iface) ? ArpZone.lan : ArpZone.other));

      out.add(ArpNeighbor(
        ip: ip,
        iface: iface,
        mac: zeroMac ? '' : mac,
        state: state.isEmpty ? (failed ? 'FAILED' : 'UNKNOWN') : state,
        zone: zone,
        raw: line,
      ));
    }
    return out;
  }

  static bool _isWanIface(String iface) {
    final i = iface.toLowerCase();
    if (i.isEmpty) return false;
    if (i == 'eth1' || i == 'wan' || i == 'eth0.2') return true;
    if (i.startsWith('pppoe') || i.startsWith('wan')) return true;
    return false;
  }

  static bool _isLanIface(String iface) {
    final i = iface.toLowerCase();
    if (i.isEmpty) return false;
    if (i == 'br-lan' || i == 'br0' || i == 'lan' || i == 'eth0.1') return true;
    if (i.startsWith('br-lan') || i.startsWith('lan')) return true;
    if (i.startsWith('wl') || i.startsWith('wlan') || i.startsWith('ra') || i.startsWith('ap')) {
      return true;
    }
    if (i.startsWith('ath') || i.startsWith('rax') || i.startsWith('rai')) return true;
    return false;
  }

  /// 解析 `/proc/uptime` 首字段（秒）。
  static int parseUptime(String raw) {
    final token = raw.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty);
    if (token.isEmpty) return 0;
    final v = double.tryParse(token.first) ?? 0;
    return v.isFinite ? v.floor() : 0;
  }

  /// 按 `__WB_<TAG>__` 标记切分批量命令输出。
  static Map<String, String> _splitMarked(String text) {
    final markers = <String, String>{};
    final re = RegExp(r'__WB_([A-Z]+)__');
    final matches = re.allMatches(text).toList();
    for (var i = 0; i < matches.length; i++) {
      final tag = matches[i].group(1)!;
      if (tag == 'END') continue;
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      markers[tag] = text.substring(start, end).trim();
    }
    return markers;
  }

  /// 整理 SN：取首个非空有效行。
  static String _formatSerial(String raw) {
    for (final line in raw.split(RegExp(r'[\r\n]+'))) {
      final v = line.trim();
      if (v.isEmpty) continue;
      if (_looksLikeShellEcho(v)) continue;
      return v;
    }
    return '';
  }

  /// 整理型号采集输出：去空、去重、过滤命令回显碎片、用 · 连接。
  static String formatModel(String raw) => _formatModel(raw);

  static String _formatModel(String raw) {
    final parts = <String>[];
    final seen = <String>{};
    for (final line in raw.split(RegExp(r'[\r\n]+'))) {
      final v = line.replaceAll(RegExp(r'\u0000'), ' ').trim();
      if (v.isEmpty) continue;
      if (_looksLikeShellEcho(v)) continue;
      if (seen.add(v.toLowerCase())) parts.add(v);
    }
    return parts.join(' · ');
  }

  /// Telnet 折行回显/命令碎片判定（例如 `del 2>/dev/null;`）。
  static bool _looksLikeShellEcho(String line) {
    final t = line.trim();
    if (t.isEmpty) return true;
    if (t.contains('2>/dev/null') || t.contains('>/dev/null')) return true;
    if (t.contains('/proc/') || t.contains('/tmp/sysinfo') || t.contains('device-tree')) {
      return true;
    }
    if (RegExp(r'\b(cat|uci|printf|echo|tr|sed|grep)\b').hasMatch(t)) return true;
    if (t.startsWith('echo ') || t.startsWith('__WB_')) return true;
    // 折行碎片：del / re.model / hardwa 等
    if (RegExp(r'^(del|model|;|null)$', caseSensitive: false).hasMatch(t)) return true;
    if (RegExp(r'^[A-Za-z0-9_.-]{1,16}\.model$', caseSensitive: false).hasMatch(t)) return true;
    if (RegExp(r'^(misc\.)?hardwa', caseSensitive: false).hasMatch(t)) return true;
    return false;
  }

  /// 解析 `iptables -L -n -v -x --line-numbers` 输出（-x 为精确计数，无 K/M/G）。
  ///
  /// 列序：`num pkts bytes target prot opt in out source destination [extra...]`
  /// 其中 `num` 仅在 `--line-numbers` 下出现，计数列可能带 K/M/G 单位。
  /// [chains] 含全部链名（含空链）。
  static ({List<LiveRule> rules, List<String> chains}) parseIptables(String text) {
    final rules = <LiveRule>[];
    final chains = <String>[];
    final seen = <String>{};
    String? chain;
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final chainMatch = RegExp(r'^Chain (\S+)').firstMatch(line);
      if (chainMatch != null) {
        chain = chainMatch.group(1);
        if (chain != null && seen.add(chain)) chains.add(chain);
        continue;
      }
      if (chain == null) continue;
      if (line.startsWith('num')) continue;
      final cols = line.split(RegExp(r'\s+'));
      if (cols.length < 8) continue;
      if (int.tryParse(cols[0]) == null) continue;

      final packets = _numWithSuffix(cols[1]);
      final bytes = _numWithSuffix(cols[2]);
      final target = cols[3];
      final prot = cols[4];
      final opt = cols[5];
      final inIface = cols[6];
      final outIface = cols[7];
      final src = cols.length > 8 ? cols[8] : '';
      final dst = cols.length > 9 ? cols[9] : '';
      final extra = cols.length > 10 ? cols.sublist(10).join(' ') : '';

      rules.add(LiveRule(
        chain: chain,
        lineNumber: int.parse(cols[0]),
        target: target,
        source: src,
        destination: dst,
        packets: packets,
        bytes: bytes,
        raw: '$prot $opt in=$inIface out=$outIface $src -> $dst $extra'.trim(),
      ));
    }
    return (rules: rules, chains: chains);
  }

  /// 兼容旧调用：仅返回规则行。
  static List<LiveRule> parseRules(String text) => parseIptables(text).rules;

  /// 读取某链第 [lineNumber] 条规则的 `iptables -S` 参数体（不含 `-A chain`）。
  Future<String> fetchRuleArgs(String chain, int lineNumber) async {
    _assertEditable(chain, lineNumber);
    final r = await session.run(
      'iptables -S ${shSingleQuote(chain)} 2>/dev/null',
      timeout: const Duration(seconds: 15),
    );
    final lines = r.combined
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.startsWith('-A '))
        .toList();
    if (lineNumber < 1 || lineNumber > lines.length) {
      throw Exception('链 $chain 不存在第 $lineNumber 条规则（当前 ${lines.length} 条）');
    }
    final raw = lines[lineNumber - 1];
    final prefix = '-A $chain ';
    if (raw.startsWith(prefix)) return raw.substring(prefix.length).trim();
    return raw.replaceFirst(RegExp(r'^-A\s+\S+\s*'), '').trim();
  }

  /// 按行号删除：`iptables -D <chain> <num>`。
  Future<void> deleteLiveRule(String chain, int lineNumber) async {
    _assertEditable(chain, lineNumber);
    final r = await session.run(
      'iptables -D ${shSingleQuote(chain)} $lineNumber && echo DEL_OK',
      timeout: const Duration(seconds: 15),
    );
    if (!r.combined.contains('DEL_OK')) {
      throw Exception('删除失败：${r.combined.trim().isEmpty ? r.stderr : r.combined}');
    }
  }

  /// 按行号替换：`iptables -R <chain> <num> <args...>`。
  Future<void> replaceLiveRule(String chain, int lineNumber, String args) async {
    _assertEditable(chain, lineNumber);
    final quoted = _quoteRuleArgs(chain, args);
    final r = await session.run(
      'iptables -R ${shSingleQuote(chain)} $lineNumber $quoted && echo REP_OK',
      timeout: const Duration(seconds: 15),
    );
    if (!r.combined.contains('REP_OK')) {
      throw Exception('替换失败：${r.combined.trim().isEmpty ? r.stderr : r.combined}');
    }
  }

  /// 新增规则：`append=true` 用 `-A`，否则 `-I <chain> 1` 插到链首。
  Future<void> insertLiveRule(String chain, String args, {bool append = false}) async {
    if (!isSafeIptablesName(chain)) {
      throw Exception('非法链名：$chain');
    }
    final quoted = _quoteRuleArgs(chain, args);
    final cmd = append
        ? 'iptables -A ${shSingleQuote(chain)} $quoted && echo ADD_OK'
        : 'iptables -I ${shSingleQuote(chain)} 1 $quoted && echo ADD_OK';
    final r = await session.run(cmd, timeout: const Duration(seconds: 15));
    if (!r.combined.contains('ADD_OK')) {
      throw Exception('新增失败：${r.combined.trim().isEmpty ? r.stderr : r.combined}');
    }
  }

  String _quoteRuleArgs(String chain, String args) {
    final normalized = IptablesRuleSpec.parse(args, chain: chain).toArgs();
    final err = IptablesRuleSpec.validateArgs(normalized);
    if (err != null) throw Exception(err);
    return normalized
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .map(shSingleQuote)
        .join(' ');
  }

  void _assertEditable(String chain, int lineNumber) {
    if (!isSafeIptablesName(chain)) {
      throw Exception('非法链名：$chain');
    }
    if (lineNumber < 1) {
      throw Exception('非法行号：$lineNumber');
    }
  }

  static int _numWithSuffix(String v) {
    final m = RegExp(r'^([\d.]+)([KMG]?)$').firstMatch(v);
    if (m == null) return 0;
    final n = double.tryParse(m.group(1)!) ?? 0;
    switch (m.group(2)) {
      case 'K':
        return (n * 1000).round();
      case 'M':
        return (n * 1000000).round();
      case 'G':
        return (n * 1000000000).round();
      default:
        return n.round();
    }
  }

  // ---------------------------------------------------------------- 生成命令

  /// 单目标的封禁命令序列（幂等：先删除同义规则再插入首条）。
  ///
  /// 每条 DROP 前插 LOG（前缀 [kHitLogPrefix]），便于命中日志解析 SRC/DST。
  List<String> buildBlockCommands(BlockTarget t) {
    final cmds = <String>[];
    final ip = t.ip;
    // 1) 清理同 IP 的既有 DROP/LOG，避免重复堆积
    cmds.add(_purgeIpDrops('FORWARD', ip));
    cmds.add(_purgeIpDrops('INPUT', ip));
    // 2) 双向 FORWARD：先 DROP 再 LOG 插到链首 → 实际顺序 LOG → DROP
    cmds.addAll(iptablesInsertDropWithLog(chain: 'FORWARD', match: '-s $ip'));
    cmds.addAll(iptablesInsertDropWithLog(chain: 'FORWARD', match: '-d $ip'));
    // 3) 可选 INPUT
    if (t.blockInput) {
      cmds.addAll(iptablesInsertDropWithLog(chain: 'INPUT', match: '-s $ip'));
    }
    // 4) 可选 MAC 链路层隔离
    if (t.mac.trim().isNotEmpty) {
      final mac = t.mac.trim().toLowerCase();
      cmds.add('if command -v ebtables >/dev/null 2>&1; then ebtables -t filter -I FORWARD -s $mac -j DROP; ebtables -t filter -I FORWARD -d $mac -j DROP; else echo NO_EBTABLES; fi');
    }
    return cmds;
  }

  List<String> buildUnblockCommands(BlockTarget t) {
    final cmds = <String>[
      _purgeIpDrops('FORWARD', t.ip),
      _purgeIpDrops('INPUT', t.ip),
    ];
    if (t.mac.trim().isNotEmpty) {
      final mac = t.mac.trim().toLowerCase();
      // ebtables 可能重复插入，循环删到删不动为止
      cmds.add(
        'if command -v ebtables >/dev/null 2>&1; then '
        'i=0; while [ \$i -lt 20 ]; do '
        'ebtables -t filter -D FORWARD -s $mac -j DROP 2>/dev/null || '
        'ebtables -t filter -D FORWARD -d $mac -j DROP 2>/dev/null || break; '
        'i=\$((i+1)); done; else echo NO_EBTABLES; fi',
      );
    }
    return cmds;
  }

  /// 彻底清除链中与该 IP 相关的 DROP/LOG（按行号扫 + 精确 -D，含 /32）。
  ///
  /// 旧实现只删 `-s IP -j DROP` 精确形态，遗漏带 /32、多余匹配项或插入位置不同的规则，
  /// 随后 firewall reload 又会把 firewall.user 残留行加回来。
  String _purgeIpDrops(String chain, String ip) {
    // BusyBox 友好：用 grep/awk 找行号，反复 -D <num>，再补精确规格删除。
    // awk 必须用单引号，否则 shell 会吞掉 \$1。
    return 'i=0; while [ \$i -lt 40 ]; do '
        'n=\$(iptables -L $chain -n --line-numbers 2>/dev/null | '
        'grep -E "^[0-9]+[[:space:]]+(DROP|LOG)[[:space:]]" | '
        'grep -E "(^|[[:space:]])$ip(/32)?([[:space:]]|\$)" | '
        "head -1 | awk '{print \$1}'); "
        '[ -z "\$n" ] && break; '
        'iptables -D $chain \$n 2>/dev/null || break; '
        'i=\$((i+1)); done; '
        'for _ in 1 2 3 4 5 6 7 8 9 10; do '
        'iptables -D $chain -s $ip -j DROP 2>/dev/null || '
        'iptables -D $chain -s $ip/32 -j DROP 2>/dev/null || '
        'iptables -D $chain -d $ip -j DROP 2>/dev/null || '
        'iptables -D $chain -d $ip/32 -j DROP 2>/dev/null || '
        'iptables -D $chain -s $ip -j LOG --log-prefix "$kHitLogPrefix" 2>/dev/null || '
        'iptables -D $chain -d $ip -j LOG --log-prefix "$kHitLogPrefix" 2>/dev/null || '
        'iptables -D $chain -s $ip -m limit --limit 2/sec --limit-burst 5 -j LOG --log-prefix "$kHitLogPrefix" 2>/dev/null || '
        'iptables -D $chain -d $ip -m limit --limit 2/sec --limit-burst 5 -j LOG --log-prefix "$kHitLogPrefix" 2>/dev/null || '
        'break; '
        'done; true';
  }

  /// 生成 /etc/firewall.user 中的持久化块（静态版本，用于未连接时预览）。
  static String renderPersistenceBlockStatic(
    List<BlockTarget> targets, {
    List<DomainBlock> domains = const [],
  }) =>
      _renderBlock(
        targets.where((t) => t.enabled).toList(),
        DateTime.now(),
        domains: domains.where((t) => t.enabled).toList(),
      );

  /// 生成 /etc/firewall.user 中的持久化块。
  String renderPersistenceBlock(
    List<BlockTarget> targets, {
    List<DomainBlock> domains = const [],
  }) =>
      _renderBlock(
        targets.where((t) => t.enabled).toList(),
        DateTime.now(),
        marker: marker,
        domains: domains.where((t) => t.enabled).toList(),
      );

  static String _renderBlock(
    List<BlockTarget> targets,
    DateTime now, {
    String marker = 'xrf',
    List<DomainBlock> domains = const [],
  }) {
    final active = targets;
    final b = StringBuffer();
    b.writeln('# >>> $marker managed block — 由 Router Firewall Manager 自动生成，请勿手工编辑 >>>');
    b.writeln('# 更新时间: ${now.toIso8601String()}');
    b.writeln('# 说明: 小米路由器 /etc/init.d/firewall 启动与 reload 时会执行本文件，');
    b.writeln('#       故此处规则在防火墙重启、路由器重启后仍会加载。');
    for (final t in active) {
      final note = t.note.trim().isEmpty ? '' : '  # ${t.note.trim()}';
      b.writeln('');
      b.writeln('# --- ${t.ip}$note');
      // 先 DROP 再 LOG 插链首 → 生效顺序 LOG → DROP
      for (final line in [
        ...iptablesInsertDropWithLog(chain: 'FORWARD', match: '-s ${t.ip}'),
        ...iptablesInsertDropWithLog(chain: 'FORWARD', match: '-d ${t.ip}'),
        if (t.blockInput)
          ...iptablesInsertDropWithLog(chain: 'INPUT', match: '-s ${t.ip}'),
      ]) {
        b.writeln(line);
      }
      if (t.mac.trim().isNotEmpty) {
        final mac = t.mac.trim().toLowerCase();
        b.writeln('if command -v ebtables >/dev/null 2>&1; then');
        b.writeln('  ebtables -t filter -I FORWARD -s $mac -j DROP');
        b.writeln('  ebtables -t filter -I FORWARD -d $mac -j DROP');
        b.writeln('else');
        b.writeln('  echo "[xrf] 警告: 内核不支持 ebtables，MAC 隔离未生效";');
        b.writeln('fi');
      }
    }
    if (domains.isNotEmpty) {
      b.writeln('');
      b.writeln('# --- domain-string（xt_string：DNS / HTTP Host / HTTPS SNI）---');
      for (final d in domains) {
        b.writeln('');
        for (final line in DomainStringRules.persistenceLines(d)) {
          b.writeln(line);
        }
      }
    }
    b.writeln('');
    b.writeln('# <<< $marker managed block end <<<');
    return b.toString();
  }

  /// 识别文件中已存在的封禁规则行（无论是否在受管块内）。
  ///
  /// 现网 /etc/firewall.user 可能包含手工写入的历史规则（不在受管块内），
  /// 这些规则同样会生效，重复写入只会造成冗余，故需在合并时去重。
  static Set<String> extractManagedIps(String firewallUserContent) {
    final ips = <String>{};
    final re = RegExp(
      r'iptables\b.*\s-[sd]\s+(\d{1,3}(?:\.\d{1,3}){3})(?:/\d+)?\b',
      caseSensitive: false,
    );
    for (final m in re.allMatches(firewallUserContent)) {
      ips.add(m.group(1)!);
    }
    return ips;
  }

  /// 从 `/etc/firewall.user` 解析回客户端封禁列表（规则→配置的逆过程）。
  ///
  /// 优先解析 `marker managed block`；若无受管块则扫描全文中的
  /// iptables/ebtables IP 规则（兼容手工历史行）。
  ///
  /// 若存在受管块，仍会并入块外的历史 IP 行：`mergeWithDedup` 为避免重复，
  /// 会把文件中已有 IP 留在受管块外，回填时必须把它们算进客户端列表。
  /// 域名仅从受管块的 `# --- domain …` 段落恢复。
  static FirewallPersistenceParseResult parsePersistenceConfig(
    String firewallUserContent, {
    String marker = 'xrf',
  }) {
    final managed = extractManagedBlockBody(firewallUserContent, marker: marker);
    final body = managed ?? firewallUserContent;
    final fromManaged = managed != null;

    final ipOrder = <String>[];
    final ipMap = <String, _ParsedIpDraft>{};
    final domainOrder = <String>[];
    final domainMap = <String, _ParsedDomainDraft>{};

    String? currentIp;
    String? currentDomain;

    void touchIp(String ip, {String? note}) {
      final key = ip.trim();
      if (key.isEmpty) return;
      final draft = ipMap.putIfAbsent(key, () {
        ipOrder.add(key);
        return _ParsedIpDraft();
      });
      if (note != null && note.trim().isNotEmpty && draft.note.isEmpty) {
        draft.note = note.trim();
      }
    }

    void touchDomain(String domain, {String? note, DomainMatchMode? matchMode}) {
      final key = DomainStringRules.normalize(domain);
      if (key.isEmpty || !DomainStringRules.isValidDomain(key)) return;
      final draft = domainMap.putIfAbsent(key, () {
        domainOrder.add(key);
        return _ParsedDomainDraft();
      });
      if (note != null && note.trim().isNotEmpty && draft.note.isEmpty) {
        draft.note = note.trim();
      }
      if (matchMode != null) draft.matchMode = matchMode;
    }

    final ipHeaderRe = RegExp(r'^#\s*---\s*(\d{1,3}(?:\.\d{1,3}){3})\b(?:\s+#\s*(.*))?$');
    final domainHeaderRe = RegExp(
      r'^#\s*---\s*domain\s+(\S+)(?:\s+(exact|loose))?(?:\s+#\s*(.*))?$',
      caseSensitive: false,
    );
    final iptablesIpRe = RegExp(
      r'^\s*iptables\b.*\s-(s|d)\s+(\d{1,3}(?:\.\d{1,3}){3})(?:/\d+)?\b',
      caseSensitive: false,
    );
    final ebtablesMacRe = RegExp(
      r'^\s*ebtables\b.*\s-[sd]\s+([0-9a-f:.-]+)\b',
      caseSensitive: false,
    );
    final dnsHexRe = RegExp(r'--hex-string\s+"([^"]+)"', caseSensitive: false);
    final httpHostRe = RegExp(r'--dport\s+80\b.*--string\s+"([^"]+)"', caseSensitive: false);
    final httpsSniRe = RegExp(r'--dport\s+443\b.*--string\s+"([^"]+)"', caseSensitive: false);

    for (final raw in body.split(RegExp(r'\r?\n'))) {
      final line = raw.trimRight();
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;

      final domainHeader = domainHeaderRe.firstMatch(trimmed);
      if (domainHeader != null) {
        currentIp = null;
        final domain = DomainStringRules.normalize(domainHeader.group(1)!);
        currentDomain = domain;
        touchDomain(
          domain,
          note: domainHeader.group(3),
          matchMode: DomainMatchModeLabel.fromKey(domainHeader.group(2)),
        );
        continue;
      }

      final ipHeader = ipHeaderRe.firstMatch(trimmed);
      if (ipHeader != null) {
        currentDomain = null;
        final ip = ipHeader.group(1)!;
        currentIp = ip;
        touchIp(ip, note: ipHeader.group(2));
        continue;
      }

      if (trimmed.startsWith('# --- domain-string')) {
        currentIp = null;
        currentDomain = null;
        continue;
      }

      if (trimmed.startsWith('#')) continue;

      final ipMatch = iptablesIpRe.firstMatch(trimmed);
      if (ipMatch != null && !trimmed.contains('-m string')) {
        final ip = ipMatch.group(2)!;
        touchIp(ip);
        currentIp ??= ip;
        currentDomain = null;
        final draft = ipMap[ip]!;
        if (RegExp(r'\bINPUT\b').hasMatch(trimmed) &&
            RegExp(r'\s-s\s+').hasMatch(trimmed)) {
          draft.blockInput = true;
        }
        continue;
      }

      final macMatch = ebtablesMacRe.firstMatch(trimmed);
      if (macMatch != null) {
        final mac = macMatch.group(1)!.trim().toLowerCase();
        if (currentIp != null) {
          final draft = ipMap[currentIp]!;
          if (draft.mac.isEmpty) draft.mac = mac;
        }
        continue;
      }

      // 域名通道：按端口区分，避免精准 HTTP/HTTPS 的 hex 被当成 DNS。
      final isDnsPort = RegExp(r'--dport\s+53\b').hasMatch(trimmed);
      final isHttpPort = RegExp(r'--dport\s+80\b').hasMatch(trimmed);
      final isHttpsPort = RegExp(r'--dport\s+443\b').hasMatch(trimmed);

      if (isDnsPort && dnsHexRe.hasMatch(trimmed)) {
        final hex = dnsHexRe.firstMatch(trimmed)!.group(1)!;
        final domain = currentDomain ?? _domainFromDnsHex(hex);
        if (domain != null) {
          final key = DomainStringRules.normalize(domain);
          final bare = hex.replaceAll('|', '');
          final exactDns = trimmed.contains('--from') || bare.endsWith('00');
          touchDomain(domain, matchMode: exactDns ? DomainMatchMode.exact : null);
          domainMap[key]!.blockDns = true;
          currentDomain = key;
        }
        continue;
      }
      if (isHttpPort && (httpHostRe.hasMatch(trimmed) || trimmed.contains('--hex-string'))) {
        final httpHex = dnsHexRe.firstMatch(trimmed);
        String? domain = currentDomain;
        DomainMatchMode? inferredMode;
        if (httpHex != null) {
          domain ??= _domainFromHttpExactHex(httpHex.group(1)!);
          inferredMode = DomainMatchMode.exact;
        } else if (httpHostRe.hasMatch(trimmed)) {
          final needle = httpHostRe.firstMatch(trimmed)!.group(1)!;
          domain ??= _domainFromHttpNeedle(needle);
          if (needle.startsWith('.')) inferredMode = DomainMatchMode.loose;
        }
        if (domain != null) {
          final key = DomainStringRules.normalize(domain);
          touchDomain(domain, matchMode: inferredMode);
          domainMap[key]!.blockHttp = true;
          currentDomain = key;
        }
        continue;
      }
      if (isHttpsPort && (httpsSniRe.hasMatch(trimmed) || trimmed.contains('--hex-string'))) {
        final httpsHex = dnsHexRe.firstMatch(trimmed);
        String? domain = currentDomain;
        DomainMatchMode? inferredMode;
        if (httpsHex != null) {
          domain ??= _domainFromHttpsExactHex(httpsHex.group(1)!);
          inferredMode = DomainMatchMode.exact;
        } else if (httpsSniRe.hasMatch(trimmed)) {
          final sni = httpsSniRe.firstMatch(trimmed)!.group(1)!;
          domain ??= DomainStringRules.normalize(sni);
          inferredMode = DomainMatchMode.loose;
        }
        if (domain != null && DomainStringRules.isValidDomain(domain)) {
          final key = DomainStringRules.normalize(domain);
          touchDomain(domain, matchMode: inferredMode);
          domainMap[key]!.blockHttps = true;
          currentDomain = key;
        }
        continue;
      }
    }

    // 受管块存在时，再扫描块外历史手工 IP（mergeWithDedup 刻意不写入块内）。
    if (fromManaged) {
      currentIp = null;
      currentDomain = null;
      final beginTag = '# >>> $marker managed block';
      final endTag = '# <<< $marker managed block end';
      var inside = false;
      for (final raw in firewallUserContent.split(RegExp(r'\r?\n'))) {
        final line = raw.trimRight();
        final trimmed = line.trim();
        if (trimmed.startsWith(beginTag)) {
          inside = true;
          continue;
        }
        if (trimmed.startsWith(endTag)) {
          inside = false;
          continue;
        }
        if (inside || trimmed.isEmpty || trimmed.startsWith('#')) continue;

        final ipMatch = iptablesIpRe.firstMatch(trimmed);
        if (ipMatch != null && !trimmed.contains('-m string')) {
          final ip = ipMatch.group(2)!;
          if (ip == '0.0.0.0') continue;
          touchIp(ip);
          final draft = ipMap[ip]!;
          if (RegExp(r'\bINPUT\b').hasMatch(trimmed) &&
              RegExp(r'\s-s\s+').hasMatch(trimmed)) {
            draft.blockInput = true;
          }
          continue;
        }

        final macMatch = ebtablesMacRe.firstMatch(trimmed);
        if (macMatch != null && currentIp != null) {
          final draft = ipMap[currentIp]!;
          if (draft.mac.isEmpty) {
            draft.mac = macMatch.group(1)!.trim().toLowerCase();
          }
        }
      }
    }

    // 非受管全文回退时，不把偶然 string 规则当成受管域名，除非有 domain 头。
    final domains = <DomainBlock>[];
    if (fromManaged) {
      for (final key in domainOrder) {
        final d = domainMap[key]!;
        domains.add(DomainBlock(
          domain: key,
          note: d.note,
          enabled: true,
          blockDns: d.blockDns,
          blockHttp: d.blockHttp,
          blockHttps: d.blockHttps,
          matchMode: d.matchMode,
        ));
      }
    }

    final targets = <BlockTarget>[
      for (final key in ipOrder)
        BlockTarget(
          ip: key,
          note: ipMap[key]!.note,
          mac: ipMap[key]!.mac,
          blockInput: ipMap[key]!.blockInput,
          enabled: true,
        ),
    ];

    return FirewallPersistenceParseResult(targets: targets, domains: domains);
  }

  /// 从现网 iptables 快照提取封禁 IP / 域名（规则→列表的另一条路径）。
  ///
  /// 仅识别 FORWARD/INPUT 上针对具体主机的 DROP，以及 xt_string 域名规则；
  /// 忽略 `0.0.0.0/0` 通配、fw3 跳转链与空 target。
  static FirewallPersistenceParseResult parseLiveRules(List<LiveRule> rules) {
    final ipOrder = <String>[];
    final ipMap = <String, _ParsedIpDraft>{};
    final domainOrder = <String>[];
    final domainMap = <String, _ParsedDomainDraft>{};

    void touchIp(String ip, {bool blockInput = false}) {
      final key = _hostIp(ip);
      if (key == null) return;
      final draft = ipMap.putIfAbsent(key, () {
        ipOrder.add(key);
        return _ParsedIpDraft();
      });
      if (blockInput) draft.blockInput = true;
    }

    void touchDomain(
      String domain, {
      bool dns = false,
      bool http = false,
      bool https = false,
      DomainMatchMode? matchMode,
    }) {
      final key = DomainStringRules.normalize(domain);
      if (key.isEmpty || !DomainStringRules.isValidDomain(key)) return;
      final draft = domainMap.putIfAbsent(key, () {
        domainOrder.add(key);
        return _ParsedDomainDraft();
      });
      if (dns) draft.blockDns = true;
      if (http) draft.blockHttp = true;
      if (https) draft.blockHttps = true;
      if (matchMode != null) draft.matchMode = matchMode;
    }

    final stringRe = RegExp(r'STRING\s+match\s+"([^"]+)"', caseSensitive: false);
    final hexRe = RegExp(r'\|([0-9a-fA-F]+)\|');

    for (final r in rules) {
      if (r.target != 'DROP') continue;
      if (r.chain != 'FORWARD' && r.chain != 'INPUT') continue;

      final raw = r.raw;
      final stringMatch = stringRe.firstMatch(raw);
      if (stringMatch != null) {
        final needle = stringMatch.group(1)!;
        final isDns = RegExp(r'\bdpt:53\b').hasMatch(raw);
        final isHttp = RegExp(r'\bdpt:80\b').hasMatch(raw);
        final isHttps = RegExp(r'\bdpt:443\b').hasMatch(raw);
        String? domain;
        DomainMatchMode? mode;
        if (hexRe.hasMatch(needle)) {
          final bare = needle.replaceAll('|', '');
          if (isHttps) {
            domain = _domainFromHttpsExactHex(needle);
            mode = DomainMatchMode.exact;
          } else if (isHttp) {
            domain = _domainFromHttpExactHex(needle);
            mode = DomainMatchMode.exact;
          } else {
            domain = _domainFromDnsHex(needle);
            mode = bare.endsWith('00') ? DomainMatchMode.exact : DomainMatchMode.loose;
          }
        } else {
          domain = _domainFromHttpNeedle(needle);
          if (needle.startsWith('.')) mode = DomainMatchMode.loose;
        }
        if (domain != null) {
          touchDomain(
            domain,
            dns: isDns || (!isHttp && !isHttps && hexRe.hasMatch(needle)),
            http: isHttp || (!isDns && !isHttps && !hexRe.hasMatch(needle)),
            https: isHttps,
            matchMode: mode,
          );
        }
        continue;
      }

      // 纯 IP DROP：排除 any→any。
      final srcHost = _hostIp(r.source);
      final dstHost = _hostIp(r.destination);
      if (srcHost == null && dstHost == null) continue;

      if (r.chain == 'INPUT' && srcHost != null) {
        touchIp(srcHost, blockInput: true);
        continue;
      }
      if (srcHost != null) touchIp(srcHost);
      if (dstHost != null) touchIp(dstHost);
    }

    return FirewallPersistenceParseResult(
      targets: [
        for (final key in ipOrder)
          BlockTarget(
            ip: key,
            blockInput: ipMap[key]!.blockInput,
            enabled: true,
          ),
      ],
      domains: [
        for (final key in domainOrder)
          DomainBlock(
            domain: key,
            enabled: true,
            blockDns: domainMap[key]!.blockDns,
            blockHttp: domainMap[key]!.blockHttp,
            blockHttps: domainMap[key]!.blockHttps,
            matchMode: domainMap[key]!.matchMode,
          ),
      ],
    );
  }

  /// 合并多路解析结果（配置文件 + 现网）；同 IP/域名保留备注，通道取并集。
  static FirewallPersistenceParseResult mergeParseResults(
    Iterable<FirewallPersistenceParseResult> parts,
  ) {
    final ipOrder = <String>[];
    final ipMap = <String, BlockTarget>{};
    final domainOrder = <String>[];
    final domainMap = <String, DomainBlock>{};

    for (final part in parts) {
      for (final t in part.targets) {
        final existing = ipMap[t.ip];
        if (existing == null) {
          ipOrder.add(t.ip);
          ipMap[t.ip] = BlockTarget(
            ip: t.ip,
            note: t.note,
            mac: t.mac,
            blockInput: t.blockInput,
            enabled: t.enabled,
            createdAt: t.createdAt,
          );
        } else {
          if (existing.note.isEmpty && t.note.isNotEmpty) existing.note = t.note;
          if (existing.mac.isEmpty && t.mac.isNotEmpty) existing.mac = t.mac;
          if (t.blockInput) existing.blockInput = true;
          if (t.enabled) existing.enabled = true;
        }
      }
      for (final d in part.domains) {
        final key = DomainStringRules.normalize(d.domain);
        final existing = domainMap[key];
        if (existing == null) {
          domainOrder.add(key);
          domainMap[key] = DomainBlock(
            domain: key,
            note: d.note,
            enabled: d.enabled,
            blockDns: d.blockDns,
            blockHttp: d.blockHttp,
            blockHttps: d.blockHttps,
            matchMode: d.matchMode,
            createdAt: d.createdAt,
          );
        } else {
          if (existing.note.isEmpty && d.note.isNotEmpty) existing.note = d.note;
          if (d.enabled) existing.enabled = true;
          if (d.blockDns) existing.blockDns = true;
          if (d.blockHttp) existing.blockHttp = true;
          if (d.blockHttps) existing.blockHttps = true;
          if (d.matchMode == DomainMatchMode.exact) {
            existing.matchMode = DomainMatchMode.exact;
          }
        }
      }
    }

    return FirewallPersistenceParseResult(
      targets: [for (final k in ipOrder) ipMap[k]!],
      domains: [for (final k in domainOrder) domainMap[k]!],
    );
  }

  static String? _hostIp(String raw) {
    final s = raw.trim();
    final m = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3})(?:/32)?$').firstMatch(s);
    if (m == null) return null;
    final ip = m.group(1)!;
    if (ip == '0.0.0.0') return null;
    return ip;
  }

  /// 提取受管块正文（不含 begin/end 标记行）；无则返回 null。
  static String? extractManagedBlockBody(
    String content, {
    String marker = 'xrf',
  }) {
    final beginTag = '# >>> $marker managed block';
    final endTag = '# <<< $marker managed block end';
    final lines = content.split('\n');
    final out = <String>[];
    var inside = false;
    var found = false;
    for (final line in lines) {
      if (line.startsWith(beginTag)) {
        inside = true;
        found = true;
        continue;
      }
      if (line.startsWith(endTag)) {
        inside = false;
        continue;
      }
      if (inside) out.add(line);
    }
    if (!found) return null;
    return out.join('\n');
  }

  static String? _domainFromHttpNeedle(String needle) {
    var s = needle.trim();
    if (s.toLowerCase().startsWith('host:')) {
      s = s.substring(5).trim();
    } else if (s.startsWith('.')) {
      s = s.substring(1);
    }
    // 去掉可能残留的 CR
    s = s.replaceAll('\r', '').replaceAll('\n', '');
    final d = DomainStringRules.normalize(s);
    return DomainStringRules.isValidDomain(d) ? d : null;
  }

  /// 精准 HTTP hex：`Host: domain\r` → domain。
  static String? _domainFromHttpExactHex(String hex) {
    final bytes = _decodeHexBytes(hex);
    if (bytes == null || bytes.isEmpty) return null;
    final text = String.fromCharCodes(bytes);
    return _domainFromHttpNeedle(text);
  }

  /// 精准 HTTPS SNI hex：`|00LL|` + ascii host → domain。
  static String? _domainFromHttpsExactHex(String hex) {
    final bytes = _decodeHexBytes(hex);
    if (bytes == null || bytes.length < 3) return null;
    final len = (bytes[0] << 8) | bytes[1];
    if (len <= 0 || bytes.length < 2 + len) return null;
    final host = String.fromCharCodes(bytes.sublist(2, 2 + len));
    final d = DomainStringRules.normalize(host);
    return DomainStringRules.isValidDomain(d) ? d : null;
  }

  static List<int>? _decodeHexBytes(String hex) {
    var s = hex.trim();
    if (s.startsWith('|')) s = s.substring(1);
    if (s.endsWith('|')) s = s.substring(0, s.length - 1);
    if (s.isEmpty || s.length.isOdd) return null;
    final bytes = <int>[];
    for (var i = 0; i + 2 <= s.length; i += 2) {
      final v = int.tryParse(s.substring(i, i + 2), radix: 16);
      if (v == null) return null;
      bytes.add(v);
    }
    return bytes;
  }

  static String? _domainFromDnsHex(String hex) {
    // |076578616d706c6503636f6d| 或带根 null |…00| → example.com
    var s = hex.trim();
    if (s.startsWith('|')) s = s.substring(1);
    if (s.endsWith('|')) s = s.substring(0, s.length - 1);
    if (s.isEmpty || s.length.isOdd) return null;
    final labels = <String>[];
    var i = 0;
    while (i + 2 <= s.length) {
      final len = int.tryParse(s.substring(i, i + 2), radix: 16);
      if (len == null) return null;
      i += 2;
      if (len == 0) break; // 根标签，精准 QNAME 结尾
      if (i + len * 2 > s.length) return null;
      final bytes = <int>[];
      for (var b = 0; b < len; b++) {
        final v = int.tryParse(s.substring(i, i + 2), radix: 16);
        if (v == null) return null;
        bytes.add(v);
        i += 2;
      }
      labels.add(String.fromCharCodes(bytes));
    }
    if (labels.isEmpty) return null;
    final d = DomainStringRules.normalize(labels.join('.'));
    return DomainStringRules.isValidDomain(d) ? d : null;
  }

  /// 剥离受管块后的文件正文（用于识别历史手工规则）。
  String stripManagedBlock(String existing) {
    final beginTag = '# >>> $marker managed block';
    final endTag = '# <<< $marker managed block end';
    final lines = existing.split('\n');
    final out = <String>[];
    var skipping = false;
    for (final line in lines) {
      if (line.startsWith(beginTag)) {
        skipping = true;
        continue;
      }
      if (line.startsWith(endTag)) {
        skipping = false;
        continue;
      }
      if (!skipping) out.add(line);
    }
    return out.join('\n');
  }

  /// 从正文中删除指定 IP / MAC 相关的 iptables、ebtables 行及对应注释。
  ///
  /// 覆盖：`-I/-A`、有无插入位置、`/32`、ebtables MAC、仅含该 IP 的注释行。
  static String removeLegacyIpLines(
    String content,
    Iterable<String> ips, {
    Iterable<String> macs = const [],
  }) {
    final set = ips.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    final macSet = macs.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();
    if (set.isEmpty && macSet.isEmpty) return content;

    final iptablesRe = RegExp(
      r'^\s*iptables\b.*\s-[sd]\s+(\d{1,3}(?:\.\d{1,3}){3})(?:/\d+)?\b',
      caseSensitive: false,
    );
    final ebtablesRe = RegExp(
      r'^\s*ebtables\b.*\s-[sd]\s+([0-9a-f:.-]+)\b',
      caseSensitive: false,
    );

    final out = <String>[];
    for (final line in content.split('\n')) {
      final trimmed = line.trimLeft();

      final im = iptablesRe.firstMatch(trimmed);
      if (im != null && set.contains(im.group(1))) continue;

      if (trimmed.toLowerCase().startsWith('iptables')) {
        var hit = false;
        for (final ip in set) {
          if (RegExp('(^|\\s)${RegExp.escape(ip)}(/\\d+)?(\\s|\\b|\$)').hasMatch(trimmed)) {
            hit = true;
            break;
          }
        }
        if (hit) continue;
      }

      final em = ebtablesRe.firstMatch(trimmed);
      if (em != null && macSet.contains(em.group(1)!.toLowerCase())) continue;

      if (trimmed.startsWith('#')) {
        var dropComment = false;
        for (final ip in set) {
          if (RegExp('(^|\\s|#)${RegExp.escape(ip)}(\\s|\\b|\$)').hasMatch(trimmed)) {
            dropComment = true;
            break;
          }
        }
        if (!dropComment) {
          for (final mac in macSet) {
            if (trimmed.toLowerCase().contains(mac)) {
              dropComment = true;
              break;
            }
          }
        }
        if (dropComment) continue;
      }
      out.add(line);
    }
    return out.join('\n');
  }

  /// 用新块替换文件中既有的受管块；无块则追加。
  ///
  /// 重要：受管块之外的历史规则（现网 mangle DSCP、手工封禁等）一律保留，
  /// 仅当某 IP 已存在于历史规则中时，才从受管块里剔除该 IP，避免重复插入。
  String mergeFirewallUser(String existing, String newBlock) {
    final beginTag = '# >>> $marker managed block';
    final endTag = '# <<< $marker managed block end';
    final lines = existing.split('\n');
    final out = <String>[];
    var skipping = false;
    var replaced = false;
    for (final line in lines) {
      if (line.startsWith(beginTag)) {
        skipping = true;
        if (!replaced) {
          out.addAll(newBlock.trimRight().split('\n'));
          replaced = true;
        }
        continue;
      }
      if (line.startsWith(endTag)) {
        skipping = false;
        continue;
      }
      if (!skipping) out.add(line);
    }
    if (!replaced) {
      final joined = out.join('\n').trimRight();
      return '${joined.isEmpty ? '' : '$joined\n\n'}$newBlock';
    }
    return out.join('\n');
  }

  /// 合并时剔除已存在于历史正文中的 IP，避免受管块重复插入。
  String mergeWithDedup(
    String existing,
    List<BlockTarget> active, {
    List<DomainBlock> domains = const [],
  }) {
    final legacyBody = stripManagedBlock(existing);
    final legacyIps = extractManagedIps(legacyBody);
    final toWrite = active.where((t) => !legacyIps.contains(t.ip)).toList();
    // 域名 string 规则始终写入受管块（历史手工行按域名清理，不做 IP 式去重）
    return mergeFirewallUser(
      existing,
      renderPersistenceBlock(toWrite, domains: domains),
    );
  }

  /// 从正文删除指定域名相关的 string 规则行与注释。
  static String removeLegacyDomainLines(String content, Iterable<String> domains) {
    final set = domains
        .map(DomainStringRules.normalize)
        .where((e) => e.isNotEmpty)
        .toSet();
    if (set.isEmpty) return content;
    final out = <String>[];
    for (final line in content.split('\n')) {
      final trimmed = line.trimLeft();
      var drop = false;
      for (final d in set) {
        if (trimmed.startsWith('#') &&
            RegExp('(^|\\s|#)domain\\s+${RegExp.escape(d)}(\\s|\\b|\$)').hasMatch(trimmed)) {
          drop = true;
          break;
        }
        if (trimmed.startsWith('iptables') &&
            DomainStringRules.textHasDomainRule(trimmed, d, kind: 'dns')) {
          drop = true;
          break;
        }
        if (trimmed.startsWith('iptables') &&
            DomainStringRules.textHasDomainRule(trimmed, d, kind: 'http')) {
          drop = true;
          break;
        }
        if (trimmed.startsWith('iptables') &&
            DomainStringRules.textHasDomainRule(trimmed, d, kind: 'https')) {
          drop = true;
          break;
        }
      }
      if (!drop) out.add(line);
    }
    return out.join('\n');
  }

  /// 写入远程文件：逐条短 `printf` 追加。
  ///
  /// 日志已证实：大块/批量命令会触发 `SSH connection closed`。
  /// 小米 dropbear 对 exec 命令长度很苛刻（常见上限约 1KB），因此：
  /// - 每次 SSH 只跑一条短命令
  /// - 单段正文约 180 字符（留出引号转义与 `sh -c` 外壳）
  Future<CommandResult> writeFile(String path, String content) async {
    final tmp = '$path.xrf.tmp';
    final body = content.endsWith('\n') ? content : '$content\n';

    // dropbear MAX_CMD_LEN 常见 1024；`sh -c 'printf %s '\''…'\'' >> …'` 有固定开销
    const chunkSize = 180;
    final init = await session.run(
      'mkdir -p /tmp/xrf && rm -f $tmp && : > $tmp && echo INIT_OK',
      timeout: const Duration(seconds: 15),
    );
    if (!init.combined.contains('INIT_OK')) {
      return CommandResult(
        command: 'writeFile:init',
        stdout: init.stdout,
        stderr: '初始化临时文件失败\n${init.stderr}',
        exitCode: init.exitCode ?? 1,
      );
    }

    final total = (body.length + chunkSize - 1) ~/ chunkSize;
    for (var i = 0, n = 0; i < body.length; i += chunkSize, n++) {
      final end = i + chunkSize > body.length ? body.length : i + chunkSize;
      final chunk = body.substring(i, end);
      final cmd = 'printf %s ${shSingleQuote(chunk)} >> $tmp';
      // silent：避免把 firewall.user 正文刷进运行日志；超长命令本身也会加重会话负担
      final r = await session.run(
        cmd,
        timeout: const Duration(seconds: 15),
        silent: true,
      );
      if (r.exitCode != null && r.exitCode != 0) {
        return CommandResult(
          command: 'writeFile:chunk $n/$total',
          stdout: r.stdout,
          stderr: '分块写入失败 ($n/$total, len=${cmd.length})\n${r.stderr}',
          exitCode: r.exitCode,
        );
      }
    }

    return session.run(
      'chmod 755 $tmp && mv $tmp $path && echo WRITE_OK',
      timeout: const Duration(seconds: 15),
    );
  }

  // ---------------------------------------------------------------- 高层操作

  /// 在已有 SSH 会话上排队，逐条执行命令（不拼成超长 `sh -c`）。
  Future<CommandResult?> _runQueued(
    List<String> cmds, {
    required String label,
    Duration timeout = const Duration(seconds: 20),
    bool silent = false,
  }) async {
    if (cmds.isEmpty) return null;
    CommandResult? last;
    for (var i = 0; i < cmds.length; i++) {
      last = await session.run(
        cmds[i],
        timeout: timeout,
        silent: silent,
      );
      if (last.exitCode != null && last.exitCode != 0 && last.exitCode != 124) {
        // iptables -D 找不到规则时常非 0，调用方多数可忽略；真正通道关闭会抛异常
      }
    }
    return last;
  }

  /// 应用封禁：执行规则 -> 写持久化 -> 校验。
  ///
  /// [extraStripIps] / [extraStripMacs]：刚从列表删除的目标，需一并从 firewall.user 清掉，
  /// 否则随后的 firewall reload 会把残留行加回运行时。
  ///
  /// [reloadFirewall] 默认 false：避免小米路由 reload 打断 SSH。
  /// 需要验证开机脚本时，可在「持久化」页单独点重启防火墙。
  Future<OperationReport> applyAll(
    List<BlockTarget> targets, {
    List<DomainBlock> domains = const [],
    Iterable<String> extraStripIps = const [],
    Iterable<String> extraStripMacs = const [],
    Iterable<String> extraStripDomains = const [],
    bool reloadFirewall = false,
  }) async {
    final steps = <CommandResult>[];
    final active = targets.where((t) => t.enabled).toList();
    final activeDomains = domains.where((t) => t.enabled).toList();

    final runtimeCmds = <String>[
      for (final t in active) ...buildBlockCommands(t),
      for (final d in activeDomains) ...DomainStringRules.buildBlockCommands(d),
    ];
    final runtime = await _runQueued(
      runtimeCmds,
      label: 'apply runtime IP ${active.length} / domain ${activeDomains.length}',
    );
    if (runtime != null) steps.add(runtime);

    // 持久化：清掉「已禁用 / 刚删除」目标的历史行，再写受管块，避免 reload 加回
    final existing = (await session.run('cat $firewallUserPath 2>/dev/null')).combined;
    final disabled = targets.where((t) => !t.enabled).toList();
    final disabledDomains = domains.where((t) => !t.enabled).toList();
    final stripIps = <String>{
      ...disabled.map((t) => t.ip),
      ...extraStripIps,
    };
    final stripMacs = <String>{
      ...disabled.map((t) => t.mac),
      ...extraStripMacs,
    };
    final stripDomains = <String>{
      ...disabledDomains.map((t) => DomainStringRules.normalize(t.domain)),
      ...extraStripDomains.map(DomainStringRules.normalize),
    }.where((e) => e.isNotEmpty).toSet();

    final stripRuntimeCmds = <String>[
      for (final d in [
        ...disabledDomains,
        ...extraStripDomains.map((name) => DomainBlock(domain: name, enabled: false)),
      ])
        ...DomainStringRules.buildUnblockCommands(d),
      // 无 reload 时也清掉已删目标的现网残留
      for (final ip in stripIps) ...[
        _purgeIpDrops('FORWARD', ip),
        _purgeIpDrops('INPUT', ip),
      ],
      for (final mac in stripMacs.where((m) => m.trim().isNotEmpty))
        'if command -v ebtables >/dev/null 2>&1; then '
            'i=0; while [ \$i -lt 20 ]; do '
            'ebtables -t filter -D FORWARD -s ${mac.trim().toLowerCase()} -j DROP 2>/dev/null || '
            'ebtables -t filter -D FORWARD -d ${mac.trim().toLowerCase()} -j DROP 2>/dev/null || break; '
            'i=\$((i+1)); done; fi',
    ];
    final stripRuntime = await _runQueued(stripRuntimeCmds, label: 'strip disabled');
    if (stripRuntime != null) steps.add(stripRuntime);

    var cleanedBody = removeLegacyIpLines(
      stripManagedBlock(existing),
      stripIps,
      macs: stripMacs,
    );
    cleanedBody = removeLegacyDomainLines(cleanedBody, stripDomains);
    final merged = mergeWithDedup(cleanedBody, active, domains: activeDomains);
    final write = await writeFile(firewallUserPath, merged);
    steps.add(write);

    if (reloadFirewall) {
      // 可选：验证脚本；小米路由上常会打断 SSH，默认关闭
      final reload = await session.run(
          '(/etc/init.d/firewall reload || fw3 reload) >/dev/null 2>&1; iptables -L FORWARD -n | head -20');
      steps.add(reload);
      final postReloadCmds = <String>[
        for (final ip in stripIps) ...[
          _purgeIpDrops('FORWARD', ip),
          _purgeIpDrops('INPUT', ip),
        ],
        for (final mac in stripMacs.where((m) => m.trim().isNotEmpty))
          'if command -v ebtables >/dev/null 2>&1; then '
              'i=0; while [ \$i -lt 20 ]; do '
              'ebtables -t filter -D FORWARD -s ${mac.trim().toLowerCase()} -j DROP 2>/dev/null || '
              'ebtables -t filter -D FORWARD -d ${mac.trim().toLowerCase()} -j DROP 2>/dev/null || break; '
              'i=\$((i+1)); done; fi',
        for (final name in stripDomains)
          ...DomainStringRules.buildUnblockCommands(DomainBlock(domain: name)),
      ];
      final postReload = await _runQueued(postReloadCmds, label: 'post-reload strip');
      if (postReload != null) steps.add(postReload);
    }

    final snap = await snapshot();
    final audit = _audit(targets, snap);
    final domainOk = activeDomains.every((d) => DomainStringRules.fullyLive(snap, d));
    final ok = write.combined.contains('WRITE_OK') && audit.every((a) => a.ok) && domainOk;
    return OperationReport(
      title: '应用封禁（IP ${active.length} / 域名 ${activeDomains.length}）',
      ok: ok,
      steps: steps,
      message: ok
          ? (reloadFirewall
              ? '规则已插入并写入 $firewallUserPath，已 reload 验证。'
              : '规则已插入 FORWARD/INPUT 并写入 $firewallUserPath（未 reload，避免断线）。')
          : '部分步骤未达预期，请查看命令记录与核查结果。',
      snapshot: snap,
      audit: audit,
    );
  }

  /// 解封：删除运行时规则并重写持久化文件。
  ///
  /// 同时清除受管块外对应 IP / 域名的历史手工行，避免后续 firewall reload 把已解封目标加回来。
  Future<OperationReport> removeAll(
    List<BlockTarget> targets, {
    required List<BlockTarget> remaining,
    List<DomainBlock> removedDomains = const [],
    List<DomainBlock> remainingDomains = const [],
  }) async {
    final steps = <CommandResult>[];
    final unblock = await _runQueued(
      [
        for (final t in targets) ...buildUnblockCommands(t),
        for (final d in removedDomains) ...DomainStringRules.buildUnblockCommands(d),
      ],
      label: 'remove runtime',
    );
    if (unblock != null) steps.add(unblock);
    final existing = (await session.run('cat $firewallUserPath 2>/dev/null')).combined;
    final removedIps = targets.map((t) => t.ip).toSet();
    final removedMacs = targets.map((t) => t.mac).where((m) => m.trim().isNotEmpty);
    final removedDomainNames = removedDomains
        .map((d) => DomainStringRules.normalize(d.domain))
        .where((e) => e.isNotEmpty);
    // 受管块 + 历史手工行一并清掉，避免后续 firewall reload 加回
    var cleanedLegacy = removeLegacyIpLines(
      stripManagedBlock(existing),
      removedIps,
      macs: removedMacs,
    );
    cleanedLegacy = removeLegacyDomainLines(cleanedLegacy, removedDomainNames);
    final base = cleanedLegacy.trimRight().isEmpty
        ? ''
        : '${cleanedLegacy.trimRight()}\n\n';
    final active = remaining.where((t) => t.enabled).toList();
    final activeDomains = remainingDomains.where((t) => t.enabled).toList();
    final merged = mergeWithDedup(base, active, domains: activeDomains);
    final write = await writeFile(firewallUserPath, merged);
    steps.add(write);

    var snap = await snapshot();
    // 若运行时或持久化仍残留，再强制清一轮
    final residual = targets
        .where((t) => snap.forwardBlocked(t.ip) || snap.inputBlocked(t.ip) || snap.persisted(t.ip))
        .toList();
    final residualDomains = removedDomains.where((d) {
      final live = snap.rules.map((r) => '${r.chain} ${r.target} ${r.raw}').join('\n');
      return DomainStringRules.textHasDomainRule(live, d.domain, kind: 'dns') ||
          DomainStringRules.textHasDomainRule(live, d.domain, kind: 'http') ||
          DomainStringRules.textHasDomainRule(live, d.domain, kind: 'https') ||
          DomainStringRules.textHasDomainRule(snap.firewallUser, d.domain, kind: 'dns') ||
          DomainStringRules.textHasDomainRule(snap.firewallUser, d.domain, kind: 'http') ||
          DomainStringRules.textHasDomainRule(snap.firewallUser, d.domain, kind: 'https');
    }).toList();
    if (residual.isNotEmpty || residualDomains.isNotEmpty) {
      final residualUnblock = await _runQueued(
        [
          for (final t in residual) ...buildUnblockCommands(t),
          for (final d in residualDomains) ...DomainStringRules.buildUnblockCommands(d),
        ],
        label: 'remove residual',
      );
      if (residualUnblock != null) steps.add(residualUnblock);
      final again = (await session.run('cat $firewallUserPath 2>/dev/null')).combined;
      var cleanedAgain = removeLegacyIpLines(
        stripManagedBlock(again),
        residual.map((t) => t.ip),
        macs: residual.map((t) => t.mac),
      );
      cleanedAgain = removeLegacyDomainLines(
        cleanedAgain,
        residualDomains.map((d) => DomainStringRules.normalize(d.domain)),
      );
      final base2 = cleanedAgain.trimRight().isEmpty ? '' : '${cleanedAgain.trimRight()}\n\n';
      final rewrite =
          await writeFile(firewallUserPath, mergeWithDedup(base2, active, domains: activeDomains));
      steps.add(rewrite);
      snap = await snapshot();
    }

    final stillThere = targets
        .where((t) => snap.forwardBlocked(t.ip) || snap.inputBlocked(t.ip) || snap.persisted(t.ip))
        .toList();
    final stillDomains = removedDomains.where((d) {
      final live = snap.rules.map((r) => '${r.chain} ${r.target} ${r.raw}').join('\n');
      return DomainStringRules.textHasDomainRule(live, d.domain, kind: 'dns') ||
          DomainStringRules.textHasDomainRule(live, d.domain, kind: 'http') ||
          DomainStringRules.textHasDomainRule(live, d.domain, kind: 'https') ||
          DomainStringRules.textHasDomainRule(snap.firewallUser, d.domain, kind: 'dns') ||
          DomainStringRules.textHasDomainRule(snap.firewallUser, d.domain, kind: 'http') ||
          DomainStringRules.textHasDomainRule(snap.firewallUser, d.domain, kind: 'https');
    }).toList();
    final ok = write.combined.contains('WRITE_OK') && stillThere.isEmpty && stillDomains.isEmpty;
    final residualNames = [
      ...stillThere.map((t) => t.ip),
      ...stillDomains.map((d) => d.domain),
    ];
    return OperationReport(
      title: '解除封禁（IP ${targets.length} / 域名 ${removedDomains.length}）',
      ok: ok,
      steps: steps,
      message: ok
          ? '已删除运行时规则并同步更新 $firewallUserPath。'
          : '删除未完全成功，残留：${residualNames.join(", ")}。请查看命令记录。',
      snapshot: snap,
      audit: _audit(remaining, snap),
    );
  }

  /// 只重应用单个域名（改「精准/含子域」用）：清该域旧规则 → 按新模式插入 → 写持久化。
  ///
  /// 切勿走 [applyAll]：全量重打所有 IP/域名会排队上百条 SSH，界面会一直 busy 像卡死。
  Future<OperationReport> reapplyDomain(
    DomainBlock old,
    DomainBlock next, {
    required List<BlockTarget> targets,
    required List<DomainBlock> domains,
  }) async {
    final steps = <CommandResult>[];
    final cmds = <String>[
      // 无论新旧模式，先把该域名两种变体清掉
      ...DomainStringRules.buildUnblockCommands(old),
      if (DomainStringRules.normalize(old.domain) !=
          DomainStringRules.normalize(next.domain))
        ...DomainStringRules.buildUnblockCommands(next),
      if (next.enabled) ...DomainStringRules.buildInsertCommands(next),
    ];
    final runtime = await _runQueued(
      cmds,
      label: 'reapply domain ${next.domain}',
      timeout: const Duration(seconds: 15),
      silent: true,
    );
    if (runtime != null) steps.add(runtime);

    final persist = await syncPersistence(targets, domains: domains);
    steps.addAll(persist.steps);
    final snap = await snapshot();
    final liveOk = !next.enabled || DomainStringRules.fullyLive(snap, next);
    final persistOk = !next.enabled || DomainStringRules.fullyPersisted(snap, next);
    return OperationReport(
      title: '更新域名 ${next.domain}',
      ok: persist.ok && liveOk && persistOk,
      steps: steps,
      message: persist.ok && liveOk && persistOk
          ? '已按「${next.matchMode.label}」更新 ${next.domain}'
          : '已写入配置，但 ${next.domain} 仍可能未完全生效（运行时=${liveOk ? "OK" : "缺"} 持久化=${persistOk ? "OK" : "缺"}）',
      snapshot: snap,
    );
  }

  /// 仅刷新持久化文件（不改变运行时规则）。
  Future<OperationReport> syncPersistence(
    List<BlockTarget> targets, {
    List<DomainBlock> domains = const [],
  }) async {
    final existing = (await session.run('cat $firewallUserPath 2>/dev/null')).combined;
    final active = targets.where((t) => t.enabled).toList();
    final disabled = targets.where((t) => !t.enabled).toList();
    final activeDomains = domains.where((t) => t.enabled).toList();
    final disabledDomains = domains.where((t) => !t.enabled).toList();
    var cleaned = removeLegacyIpLines(
      stripManagedBlock(existing),
      disabled.map((t) => t.ip),
      macs: disabled.map((t) => t.mac),
    );
    cleaned = removeLegacyDomainLines(
      cleaned,
      disabledDomains.map((d) => DomainStringRules.normalize(d.domain)),
    );
    final merged = mergeWithDedup(cleaned, active, domains: activeDomains);
    final w = await writeFile(firewallUserPath, merged);
    return OperationReport(
      title: '同步持久化配置',
      ok: w.combined.contains('WRITE_OK'),
      steps: [w],
      message: '已将当前封禁列表（含域名 string）写入 $firewallUserPath。',
    );
  }

  /// 现网是否缺 DROP 或命中 LOG（需重打）。
  static bool _ipNeedsHeal(Snapshot snap, BlockTarget t) =>
      t.enabled &&
      (!snap.forwardBlocked(t.ip) || !snap.forwardHitLogPresent(t.ip));

  static bool _domainNeedsHeal(Snapshot snap, DomainBlock t) =>
      t.enabled &&
      (!DomainStringRules.fullyLive(snap, t) ||
          !DomainStringRules.hitLogLive(snap, t));

  /// 一键愈合专用：只补「缺失」的现网规则 + 写持久化，**不** firewall reload。
  ///
  /// - 含：缺 DROP，或已有 DROP 但缺命中 LOG（旧规则升级）
  /// - 现网补洞用 purge+插入（[buildBlockCommands]），保证 LOG 在 DROP 前
  /// - 持久化用分块 printf 写文件（避免单条命令过长撑爆 dropbear）
  Future<OperationReport> healGaps(
    List<BlockTarget> targets, {
    List<DomainBlock> domains = const [],
    required Snapshot snap,
  }) async {
    final steps = <CommandResult>[];
    var missingIps = targets.where((t) => _ipNeedsHeal(snap, t)).toList();
    var missingDomains =
        domains.where((t) => _domainNeedsHeal(snap, t)).toList();

    // 先写持久化（含 LOG 行），再补现网
    final persist = await syncPersistence(targets, domains: domains);
    steps.addAll(persist.steps);

    Future<void> patchRuntime(List<BlockTarget> ips, List<DomainBlock> doms) async {
      final runtimeCmds = <String>[
        for (final t in ips) ...buildBlockCommands(t),
        // purge 旧模式 + 按当前模式插入，避免精准/含子域残留导致检测永远对不齐
        for (final d in doms) ...DomainStringRules.buildBlockCommands(d),
      ];
      final runtime = await _runQueued(
        runtimeCmds,
        label: 'heal runtime IP ${ips.length} / domain ${doms.length}',
        timeout: const Duration(seconds: 20),
        silent: true,
      );
      if (runtime != null) steps.add(runtime);
    }

    await patchRuntime(missingIps, missingDomains);

    var after = await snapshot();
    // 仍缺则再补一轮（只打仍缺失的）
    missingIps = targets.where((t) => _ipNeedsHeal(after, t)).toList();
    missingDomains = domains.where((t) => _domainNeedsHeal(after, t)).toList();
    if (missingIps.isNotEmpty || missingDomains.isNotEmpty) {
      await patchRuntime(missingIps, missingDomains);
      after = await snapshot();
    }

    final stillLiveNames = [
      ...targets.where((t) => _ipNeedsHeal(after, t)).map((t) => t.ip),
      ...domains.where((t) => _domainNeedsHeal(after, t)).map((t) => t.domain),
    ];
    final stillPersistNames = [
      ...targets.where((t) => t.enabled && !after.persisted(t.ip)).map((t) => t.ip),
      ...domains
          .where((t) => t.enabled && !DomainStringRules.fullyPersisted(after, t))
          .map((t) => t.domain),
    ];
    final ok = persist.ok && stillLiveNames.isEmpty && stillPersistNames.isEmpty;
    return OperationReport(
      title: '一键愈合（写持久化 + 补现网）',
      ok: ok,
      steps: steps,
      message: ok
          ? '已补齐缺失规则/命中 LOG 并写入 $firewallUserPath。'
          : '愈合未完全对齐：生效或缺 LOG [${stillLiveNames.join(", ")}]；'
              '持久化缺 [${stillPersistNames.join(", ")}]',
      snapshot: after,
    );
  }

  /// 执行防火墙重启（验证持久化真实性）。
  Future<OperationReport> reloadFirewall() async {
    final r = await session.run(
        '(/etc/init.d/firewall reload 2>&1 || fw3 reload 2>&1); sleep 1; iptables -L FORWARD -n -v --line-numbers | head -20');
    final snap = await snapshot();
    return OperationReport(
      title: '重启防火墙并校验',
      ok: r.exitCode == 0 || r.ok,
      steps: [r],
      message: '防火墙已 reload，列表为 reload 后的真实状态。',
      snapshot: snap,
    );
  }

  /// 核查：逐条给出 FORWARD/INPUT/持久化/命中统计。
  List<AuditItem> _audit(List<BlockTarget> targets, Snapshot snap) {
    return targets.where((t) => t.enabled).map((t) {
      final fwd = snap.forwardBlocked(t.ip);
      final inpt = snap.inputBlocked(t.ip);
      final pers = snap.persisted(t.ip);
      final issues = <String>[
        if (!fwd) 'FORWARD 未见 DROP 规则',
        if (t.blockInput && !inpt) 'INPUT 未见 DROP 规则',
        if (!pers) '未写入 firewall.user',
      ];
      return AuditItem(
        target: t,
        lanForwardBlocked: fwd,
        lanInputBlocked: inpt,
        persistBlocked: pers,
        hitPackets: snap.hitPackets(t.ip),
        issues: issues,
      );
    }).toList();
  }

}

/// `/etc/firewall.user` 受管配置解析结果（供重连回填客户端列表）。
class FirewallPersistenceParseResult {
  const FirewallPersistenceParseResult({
    required this.targets,
    required this.domains,
  });

  final List<BlockTarget> targets;
  final List<DomainBlock> domains;

  bool get isEmpty => targets.isEmpty && domains.isEmpty;
  bool get isNotEmpty => !isEmpty;
}

class _ParsedIpDraft {
  String note = '';
  String mac = '';
  bool blockInput = false;
}

class _ParsedDomainDraft {
  String note = '';
  bool blockDns = false;
  bool blockHttp = false;
  bool blockHttps = false;
  DomainMatchMode matchMode = DomainMatchMode.loose;
}
