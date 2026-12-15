/// 域名 iptables -m string 规则：编码、校验、命令生成。
library;

import '../models/models.dart';
import 'hit_packet_log.dart';

/// DNS 标签 / HTTP Host / HTTPS SNI 的 string 匹配工具。
class DomainStringRules {
  DomainStringRules._();

  /// IPv4 + UDP + DNS 头后 QNAME 起始偏移（无 IP options 时）。
  /// 精准 DNS 用 `--from/--to` 限制窗口，避免父域 hex 命中子域查询后缀。
  static const int dnsQnameOffsetV4 = 40;

  /// 规范化用户输入：去协议、路径、端口、空白，转小写，去尾点。
  static String normalize(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.isEmpty) return '';
    s = s.replaceFirst(RegExp(r'^https?://'), '');
    s = s.split('/').first;
    s = s.split('?').first;
    s = s.split('#').first;
    // 去掉末尾端口（但保留 IPv6 风格不处理；本功能只接受域名）
    if (s.contains(':') && !s.contains(']')) {
      s = s.split(':').first;
    }
    while (s.endsWith('.')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// 是否为合法域名（不含 IP）。
  static bool isValidDomain(String raw) {
    final s = normalize(raw);
    if (s.isEmpty || s.length > 253) return false;
    if (RegExp(r'^\d{1,3}(?:\.\d{1,3}){3}$').hasMatch(s)) return false;
    final labels = s.split('.');
    if (labels.length < 2) return false;
    for (final label in labels) {
      if (label.isEmpty || label.length > 63) return false;
      if (!RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(label)) {
        return false;
      }
    }
    return true;
  }

  /// DNS 报文域名标签编码的 hex-string（含两侧 |）。
  ///
  /// 例：`example.com` → `|076578616d706c6503636f6d|`
  /// [withRootNull] 为 true 时追加根标签 `00`（精准 QNAME 用）。
  static String dnsHexString(String domain, {bool withRootNull = false}) {
    final s = normalize(domain);
    final buf = StringBuffer('|');
    for (final label in labelsOf(s)) {
      final bytes = label.codeUnits;
      buf.write(bytes.length.toRadixString(16).padLeft(2, '0'));
      for (final b in bytes) {
        buf.write(b.toRadixString(16).padLeft(2, '0'));
      }
    }
    if (withRootNull) buf.write('00');
    buf.write('|');
    return buf.toString();
  }

  /// 域名标签列表。
  static List<String> labelsOf(String domain) => normalize(domain).split('.');

  /// DNS QNAME 字节长度（含根 null）。
  static int dnsQnameByteLength(String domain) {
    final s = normalize(domain);
    if (s.isEmpty) return 1;
    var n = 1; // root null
    for (final label in labelsOf(s)) {
      n += 1 + label.length;
    }
    return n;
  }

  /// HTTPS SNI 长度前缀 + 主机名的 hex-string（精准匹配用）。
  ///
  /// 例：`example.com`（11 字节）→ `|000b6578616d706c652e636f6d|`
  static String httpsSniExactHex(String domain) {
    final s = normalize(domain);
    final buf = StringBuffer('|');
    buf.write(s.length.toRadixString(16).padLeft(4, '0'));
    for (final b in s.codeUnits) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    buf.write('|');
    return buf.toString();
  }

  /// 精准 HTTP：`Host: domain` + CR 的 hex（避免把真实 `\r` 写进 shell / firewall.user）。
  static String httpExactHostHex(String domain) {
    final s = 'Host: ${normalize(domain)}\r';
    final buf = StringBuffer('|');
    for (final b in s.codeUnits) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    buf.write('|');
    return buf.toString();
  }

  /// shell 安全转义双引号字符串。
  static String shellQuote(String s) => s.replaceAll('"', '\\"');

  /// 运行时封禁命令（幂等：先删再插）。
  static List<String> buildBlockCommands(DomainBlock t) {
    final cmds = <String>[...buildUnblockCommands(t)];
    if (!t.enabled) return cmds;
    cmds.addAll(buildInsertCommands(t));
    return cmds;
  }

  /// 仅插入（不先 purge）。愈合补洞用，避免在路由上狂扫 iptables。
  ///
  /// 每条 DROP 配 LOG，便于命中日志拿到 SRC/DST。
  static List<String> buildInsertCommands(DomainBlock t) {
    if (!t.enabled) return const [];
    final domain = normalize(t.domain);
    final cmds = <String>[];
    final exact = t.matchMode == DomainMatchMode.exact;

    if (t.blockDns) {
      // 精准 DNS：带根 null 的 QNAME。不用 --from/--to（小米 dropbear/旧 xt_string 常不支持，会导致规则插不进去）。
      final hex = dnsHexString(domain, withRootNull: exact);
      final dnsMatch =
          '-p udp --dport 53 -m string --hex-string "$hex" --algo bm --to 65535 --icase';
      cmds.addAll(iptablesInsertDropWithLog(chain: 'FORWARD', match: dnsMatch));
      cmds.addAll(iptablesInsertDropWithLog(chain: 'INPUT', match: dnsMatch));
    }
    if (t.blockHttp) {
      if (exact) {
        final hex = httpExactHostHex(domain);
        cmds.addAll(
          iptablesInsertDropWithLog(
            chain: 'FORWARD',
            match:
                '-p tcp --dport 80 -m string --hex-string "$hex" --algo bm --icase',
          ),
        );
      } else {
        for (final needle in httpMatchStrings(domain)) {
          final host = shellQuote(needle);
          cmds.addAll(
            iptablesInsertDropWithLog(
              chain: 'FORWARD',
              match:
                  '-p tcp --dport 80 -m string --string "$host" --algo bm --icase',
            ),
          );
        }
      }
    }
    if (t.blockHttps) {
      if (exact) {
        final hex = httpsSniExactHex(domain);
        cmds.addAll(
          iptablesInsertDropWithLog(
            chain: 'FORWARD',
            match:
                '-p tcp --dport 443 -m string --hex-string "$hex" --algo bm --to 512',
          ),
        );
      } else {
        final sni = shellQuote(domain);
        cmds.addAll(
          iptablesInsertDropWithLog(
            chain: 'FORWARD',
            match:
                '-p tcp --dport 443 -m string --string "$sni" --algo bm --to 512',
          ),
        );
      }
    }
    return cmds;
  }

  /// 非精准 HTTP Host 匹配串：`Host: baidu.com` + `.baidu.com`（覆盖子域）。
  static List<String> httpMatchStrings(String domain) {
    final d = normalize(domain);
    if (d.isEmpty) return const [];
    return ['Host: $d', '.$d'];
  }

  /// 运行时解封命令（按规格反复 -D）。
  ///
  /// 无论当前模式，两种变体一并清掉，便于切换「精准/含子域」后幂等重建。
  static List<String> buildUnblockCommands(DomainBlock t) {
    final domain = normalize(t.domain);
    final cmds = <String>[];
    final hexLoose = dnsHexString(domain);
    final hexExact = dnsHexString(domain, withRootNull: true);
    final from = dnsQnameOffsetV4;
    final to = from + dnsQnameByteLength(domain);
    final sni = shellQuote(domain);
    final sniHex = httpsSniExactHex(domain);
    final httpExactHex = httpExactHostHex(domain);

    cmds.add(_purgeExact(
      'FORWARD',
      '-p udp --dport 53 -m string --hex-string "$hexLoose" --algo bm --to 65535 --icase -j DROP',
    ));
    cmds.add(_purgeExact(
      'INPUT',
      '-p udp --dport 53 -m string --hex-string "$hexLoose" --algo bm --to 65535 --icase -j DROP',
    ));
    // 精准 DNS（现行：带根 null、无 --from/--to）
    cmds.add(_purgeExact(
      'FORWARD',
      '-p udp --dport 53 -m string --hex-string "$hexExact" --algo bm --to 65535 --icase -j DROP',
    ));
    cmds.add(_purgeExact(
      'INPUT',
      '-p udp --dport 53 -m string --hex-string "$hexExact" --algo bm --to 65535 --icase -j DROP',
    ));
    // 兼容清理旧版带 --from/--to 的精准 DNS
    cmds.add(_purgeExact(
      'FORWARD',
      '-p udp --dport 53 -m string --hex-string "$hexExact" --algo bm --from $from --to $to -j DROP',
    ));
    cmds.add(_purgeExact(
      'INPUT',
      '-p udp --dport 53 -m string --hex-string "$hexExact" --algo bm --from $from --to $to -j DROP',
    ));

    for (final needle in httpMatchStrings(domain)) {
      final host = shellQuote(needle);
      cmds.add(_purgeExact(
        'FORWARD',
        '-p tcp --dport 80 -m string --string "$host" --algo bm --icase -j DROP',
      ));
    }
    cmds.add(_purgeExact(
      'FORWARD',
      '-p tcp --dport 80 -m string --hex-string "$httpExactHex" --algo bm --icase -j DROP',
    ));

    cmds.add(_purgeExact(
      'FORWARD',
      '-p tcp --dport 443 -m string --string "$sni" --algo bm --to 512 -j DROP',
    ));
    cmds.add(_purgeExact(
      'FORWARD',
      '-p tcp --dport 443 -m string --hex-string "$sniHex" --algo bm --to 512 -j DROP',
    ));
    return cmds;
  }

  /// [spec] 为完整 `-j DROP` 规格；同时清对应 LOG。
  static String _purgeExact(String chain, String spec) {
    final drop = spec.trim();
    final match = drop.replaceFirst(RegExp(r'\s+-j\s+DROP\s*$'), '');
    // 3 次足够清掉常见重复插入；过长循环会让「改匹配方式」感觉卡死
    return 'for _ in 1 2 3; do '
        'iptables -D $chain $drop 2>/dev/null || true; '
        'done; '
        '${iptablesPurgeLog(chain: chain, match: match)}';
  }

  /// 写入 /etc/firewall.user 的持久化行（不含块头尾）。
  static List<String> persistenceLines(DomainBlock t) {
    final domain = normalize(t.domain);
    final lines = <String>[];
    final note = t.note.trim().isEmpty ? '' : '  # ${t.note.trim()}';
    lines.add('# --- domain $domain ${t.matchMode.key}$note');
    // 与运行时插入一致：DROP + LOG
    lines.addAll(buildInsertCommands(t));
    return lines;
  }

  static String _bareHex(String hexWithPipes) =>
      hexWithPipes.substring(1, hexWithPipes.length - 1);

  /// DNS hex 是否作为完整匹配串出现（避免 `testin.cn` 误命中 `www.testin.cn` 的后缀）。
  static bool _hasDnsHexToken(String text, String bareHex) {
    if (bareHex.isEmpty || !text.contains(bareHex)) return false;
    // iptables -S / firewall.user：--hex-string "|bare|"
    if (text.contains('|$bareHex|')) return true;
    // iptables -L：STRING match "|bare|" 或 STRING match bare
    if (RegExp('STRING match\\s+"?\\|?${RegExp.escape(bareHex)}\\|?"?', caseSensitive: false)
        .hasMatch(text)) {
      return true;
    }
    return false;
  }

  /// HTTPS SNI 是否精确匹配该域名（避免父域命中子域 SNI 字符串）。
  static bool _hasHttpsHostname(String text, String domain) {
    final d = normalize(domain);
    if (d.isEmpty) return false;
    // 现网 -L
    if (RegExp(
      'STRING match\\s+"${RegExp.escape(d)}"',
      caseSensitive: false,
    ).hasMatch(text)) {
      return true;
    }
    // firewall.user / -S
    if (text.contains('--string "$d"') || text.contains("--string '$d'")) {
      return true;
    }
    return false;
  }

  /// 文本是否含任意一条 HTTP 匹配串（单行清理用；含精准/非精准变体）。
  static bool textHasHttpNeedle(String text, String domain) {
    final d = normalize(domain);
    if (d.isEmpty) return false;
    final low = text.toLowerCase();
    for (final needle in httpMatchStrings(d)) {
      if (low.contains(needle.toLowerCase())) return true;
    }
    final httpHex = httpExactHostHex(d);
    return text.contains(httpHex) || text.contains(_bareHex(httpHex));
  }

  /// HTTP 通道是否按指定模式完整。
  static bool textHasCompleteHttpRules(
    String text,
    String domain, {
    DomainMatchMode mode = DomainMatchMode.loose,
  }) {
    final d = normalize(domain);
    if (d.isEmpty) return false;
    if (mode == DomainMatchMode.exact) {
      final hex = httpExactHostHex(d);
      return text.contains(hex) || text.contains(_bareHex(hex));
    }
    final low = text.toLowerCase();
    for (final needle in httpMatchStrings(d)) {
      if (!low.contains(needle.toLowerCase())) return false;
    }
    return true;
  }

  /// 从规则 raw / firewall.user 文本判断某域名某类规则是否存在（任意模式）。
  static bool textHasDomainRule(String text, String domain, {required String kind}) {
    final d = normalize(domain);
    if (d.isEmpty) return false;
    switch (kind) {
      case 'dns':
        final bareLoose = _bareHex(dnsHexString(d));
        final bareExact = _bareHex(dnsHexString(d, withRootNull: true));
        return _hasDnsHexToken(text, bareLoose) || _hasDnsHexToken(text, bareExact);
      case 'http':
        return textHasHttpNeedle(text, d);
      case 'https':
        final bareSni = _bareHex(httpsSniExactHex(d));
        if (text.contains(bareSni) || text.contains('|$bareSni|')) return true;
        return _hasHttpsHostname(text, d);
      default:
        return false;
    }
  }

  /// 按目标自身的 matchMode 判断通道是否齐。
  static bool textHasDomainRuleForMode(
    String text,
    DomainBlock t, {
    required String kind,
  }) {
    final d = normalize(t.domain);
    if (d.isEmpty) return false;
    final exact = t.matchMode == DomainMatchMode.exact;
    switch (kind) {
      case 'dns':
        final bareExact = _bareHex(dnsHexString(d, withRootNull: true));
        final bareLoose = _bareHex(dnsHexString(d));
        if (exact) return _hasDnsHexToken(text, bareExact);
        // 完整 token，避免父域 hex 落在子域 hex 后缀里误判
        return _hasDnsHexToken(text, bareLoose);
      case 'http':
        return textHasCompleteHttpRules(text, d, mode: t.matchMode);
      case 'https':
        if (exact) {
          final bare = _bareHex(httpsSniExactHex(d));
          return text.contains(bare) || text.contains('|$bare|');
        }
        return _hasHttpsHostname(text, d);
      default:
        return false;
    }
  }

  /// 运行时是否具备该类 string DROP。
  static bool livePresent(Snapshot snap, DomainBlock t, {required String kind}) {
    if (!t.enabled) return false;
    final joined = snap.rules.map((r) => '${r.chain} ${r.target} ${r.raw}').join('\n');
    return textHasDomainRuleForMode(joined, t, kind: kind);
  }

  /// 持久化文件是否含该类规则。
  static bool persisted(Snapshot snap, DomainBlock t, {required String kind}) {
    if (!t.enabled) return false;
    return textHasDomainRuleForMode(snap.firewallUser, t, kind: kind);
  }

  /// 该域名相关 string 规则命中包合计。
  static int hitPackets(Snapshot snap, DomainBlock t) =>
      _matchingDropRules(snap, t).fold<int>(0, (s, e) => s + e.rule.packets);

  /// 命中日志用：按通道汇总当前包数（DNS / HTTP / HTTPS 分开）。
  ///
  /// 返回 `(key, rule, packets)`；[key] 形如 `domain|DNS`。
  static List<({String key, String rule, int packets})> hitRuleCounters(
    Snapshot snap,
    DomainBlock t,
  ) {
    final d = normalize(t.domain);
    if (d.isEmpty) return const [];
    final byKind = <String, int>{};
    for (final e in _matchingDropRules(snap, t)) {
      byKind[e.kind] = (byKind[e.kind] ?? 0) + e.rule.packets;
    }
    return [
      for (final kind in const ['DNS', 'HTTP', 'HTTPS'])
        if (byKind.containsKey(kind))
          (key: '$d|$kind', rule: kind, packets: byKind[kind]!),
    ];
  }

  /// 匹配通道人话摘要（当前存在的规则，非本轮差分），如 `DNS · HTTPS`。
  static String hitRuleSummary(Snapshot snap, DomainBlock t) =>
      hitRuleCounters(snap, t).map((e) => e.rule).join(' · ');

  static List<({String kind, LiveRule rule})> _matchingDropRules(
    Snapshot snap,
    DomainBlock t,
  ) =>
      _matchingRules(snap, t, target: 'DROP');

  static List<({String kind, LiveRule rule})> _matchingLogRules(
    Snapshot snap,
    DomainBlock t,
  ) =>
      _matchingRules(snap, t, target: 'LOG');

  static List<({String kind, LiveRule rule})> _matchingRules(
    Snapshot snap,
    DomainBlock t, {
    required String target,
  }) {
    final d = normalize(t.domain);
    if (d.isEmpty) return const [];
    final hexLooseBare = _bareHex(dnsHexString(d));
    final hexExactBare = _bareHex(dnsHexString(d, withRootNull: true));
    final sniExactBare = _bareHex(httpsSniExactHex(d));
    final httpExactBare = _bareHex(httpExactHostHex(d));
    final out = <({String kind, LiveRule rule})>[];
    for (final r in snap.rules) {
      if (r.target != target) continue;
      final raw = r.raw;
      final low = raw.toLowerCase();
      final dnsHit = t.blockDns &&
          low.contains('udp') &&
          (low.contains('dpt:53') || low.contains('dport 53')) &&
          (raw.contains(hexLooseBare) || raw.contains(hexExactBare));
      final httpHit = t.blockHttp &&
          (low.contains('dpt:80') || low.contains('dport 80')) &&
          (textHasHttpNeedle(raw, d) || raw.contains(httpExactBare));
      final httpsHit = t.blockHttps &&
          (low.contains('dpt:443') || low.contains('dport 443')) &&
          (raw.contains(sniExactBare) ||
              RegExp('STRING match\\s+"?${RegExp.escape(d)}"?', caseSensitive: false)
                  .hasMatch(raw));
      if (dnsHit) {
        out.add((kind: 'DNS', rule: r));
      } else if (httpHit) {
        out.add((kind: 'HTTP', rule: r));
      } else if (httpsHit) {
        out.add((kind: 'HTTPS', rule: r));
      }
    }
    return out;
  }

  /// 已勾选通道是否都有对应的命中 LOG（用于 SRC/DST 日志）。
  static bool hitLogLive(Snapshot snap, DomainBlock t) {
    if (!t.enabled) return false;
    final kinds = <String>{
      if (t.blockDns) 'DNS',
      if (t.blockHttp) 'HTTP',
      if (t.blockHttps) 'HTTPS',
    };
    if (kinds.isEmpty) return false;
    final have = _matchingLogRules(snap, t).map((e) => e.kind).toSet();
    return kinds.every(have.contains);
  }

  /// 任一已勾选通道在运行时缺失则视为未完全生效。
  static bool fullyLive(Snapshot snap, DomainBlock t) {
    if (!t.enabled) return false;
    if (t.blockDns && !livePresent(snap, t, kind: 'dns')) return false;
    if (t.blockHttp && !livePresent(snap, t, kind: 'http')) return false;
    if (t.blockHttps && !livePresent(snap, t, kind: 'https')) return false;
    return t.blockDns || t.blockHttp || t.blockHttps;
  }

  static bool fullyPersisted(Snapshot snap, DomainBlock t) {
    if (!t.enabled) return false;
    if (t.blockDns && !persisted(snap, t, kind: 'dns')) return false;
    if (t.blockHttp && !persisted(snap, t, kind: 'http')) return false;
    if (t.blockHttps && !persisted(snap, t, kind: 'https')) return false;
    return t.blockDns || t.blockHttp || t.blockHttps;
  }
}
