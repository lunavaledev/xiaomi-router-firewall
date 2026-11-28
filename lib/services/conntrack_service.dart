/// 连接跟踪（nf_conntrack）只读解析与统计。
///
/// 小米 OpenWrt 无可用 `conntrack`/`ss -K`，向 `/proc/net/nf_conntrack`
/// 写入删除也返回 Invalid argument，因此本服务仅提供读取与摘要。
library;

import '../core/remote_session.dart';
import '../models/models.dart';

class ConntrackService {
  ConntrackService(this.session);

  final RemoteSession session;

  /// 拉取连接表与容量。
  Future<ConntrackSnapshot> fetch({bool silent = false}) async {
    final r = await session.run(
      'echo __WB_CT__; cat /proc/net/nf_conntrack 2>/dev/null; '
      'echo __WB_CT_COUNT__; cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null; '
      'echo __WB_CT_MAX__; cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null; '
      'echo __WB_END__',
      silent: silent,
      timeout: const Duration(seconds: 20),
    );
    final parts = _splitMarked(r.combined);
    final entries = parseEntries(parts['CT'] ?? '');
    final count = int.tryParse((parts['CT_COUNT'] ?? '').trim()) ?? entries.length;
    final max = int.tryParse((parts['CT_MAX'] ?? '').trim()) ?? 0;
    return ConntrackSnapshot(
      takenAt: DateTime.now(),
      entries: entries,
      count: count,
      max: max,
    );
  }

  static Map<String, String> _splitMarked(String text) {
    final map = <String, String>{};
    final re = RegExp(r'__WB_([A-Z0-9_]+)__');
    final matches = re.allMatches(text).toList();
    for (var i = 0; i < matches.length; i++) {
      final key = matches[i].group(1)!;
      if (key == 'END') continue;
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      map[key] = text.substring(start, end).trim();
    }
    return map;
  }

  /// 解析 `/proc/net/nf_conntrack` 文本。
  static List<ConntrackEntry> parseEntries(String text) {
    final out = <ConntrackEntry>[];
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final e = parseLine(line);
      if (e != null) out.add(e);
    }
    return out;
  }

  static ConntrackEntry? parseLine(String line) {
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 5) return null;
    final l3 = parts[0].toLowerCase();
    if (l3 != 'ipv4' && l3 != 'ipv6') return null;
    final proto = parts[2].toLowerCase();
    final timeout = int.tryParse(parts[4]) ?? 0;

    var i = 5;
    var state = '';
    // TCP/SCTP 等有状态字段；UDP/ICMP 直接进入 key=value。
    if (i < parts.length && !parts[i].contains('=')) {
      state = parts[i];
      i++;
    }

    final srcs = <String>[];
    final dsts = <String>[];
    final sports = <int>[];
    final dports = <int>[];
    final packets = <int>[];
    final bytes = <int>[];
    var assured = false;
    var unreplied = false;
    var mark = 0;

    for (; i < parts.length; i++) {
      final t = parts[i];
      if (t == '[ASSURED]') {
        assured = true;
        continue;
      }
      if (t == '[UNREPLIED]') {
        unreplied = true;
        continue;
      }
      final eq = t.indexOf('=');
      if (eq <= 0) continue;
      final k = t.substring(0, eq);
      final v = t.substring(eq + 1);
      switch (k) {
        case 'src':
          srcs.add(v);
        case 'dst':
          dsts.add(v);
        case 'sport':
          sports.add(int.tryParse(v) ?? 0);
        case 'dport':
          dports.add(int.tryParse(v) ?? 0);
        case 'packets':
          packets.add(int.tryParse(v) ?? 0);
        case 'bytes':
          bytes.add(int.tryParse(v) ?? 0);
        case 'mark':
          mark = int.tryParse(v) ?? 0;
        case 'type':
        case 'code':
        case 'id':
        case 'use':
        case 'secmark':
          break;
      }
    }

    if (srcs.isEmpty || dsts.isEmpty) return null;

    return ConntrackEntry(
      l3Proto: l3,
      protocol: proto,
      timeout: timeout,
      state: state,
      src: srcs[0],
      dst: dsts[0],
      sport: sports.isNotEmpty ? sports[0] : 0,
      dport: dports.isNotEmpty ? dports[0] : 0,
      packetsOrig: packets.isNotEmpty ? packets[0] : 0,
      bytesOrig: bytes.isNotEmpty ? bytes[0] : 0,
      replySrc: srcs.length > 1 ? srcs[1] : '',
      replyDst: dsts.length > 1 ? dsts[1] : '',
      replySport: sports.length > 1 ? sports[1] : 0,
      replyDport: dports.length > 1 ? dports[1] : 0,
      packetsReply: packets.length > 1 ? packets[1] : 0,
      bytesReply: bytes.length > 1 ? bytes[1] : 0,
      assured: assured,
      unreplied: unreplied,
      mark: mark,
      raw: line,
    );
  }

  static ConntrackStats summarize(Iterable<ConntrackEntry> entries, {int count = 0, int max = 0}) {
    var tcp = 0, udp = 0, icmp = 0, other = 0, ipv4 = 0, ipv6 = 0;
    final bySrc = <String, int>{};
    final byDst = <String, int>{};
    final byState = <String, int>{};
    for (final e in entries) {
      switch (e.protocol) {
        case 'tcp':
          tcp++;
        case 'udp':
          udp++;
        case 'icmp':
        case 'icmpv6':
          icmp++;
        default:
          other++;
      }
      if (e.l3Proto == 'ipv6') {
        ipv6++;
      } else {
        ipv4++;
      }
      bySrc[e.src] = (bySrc[e.src] ?? 0) + 1;
      byDst[e.dst] = (byDst[e.dst] ?? 0) + 1;
      final st = e.state.isEmpty ? (e.unreplied ? 'UNREPLIED' : '—') : e.state;
      byState[st] = (byState[st] ?? 0) + 1;
    }
    List<MapEntry<String, int>> top(Map<String, int> m, int n) {
      final list = m.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return list.take(n).toList();
    }

    return ConntrackStats(
      total: count > 0 ? count : (tcp + udp + icmp + other),
      max: max,
      tcp: tcp,
      udp: udp,
      icmp: icmp,
      other: other,
      ipv4: ipv4,
      ipv6: ipv6,
      topSources: top(bySrc, 8),
      topDestinations: top(byDst, 8),
      byState: top(byState, 12),
    );
  }
}
