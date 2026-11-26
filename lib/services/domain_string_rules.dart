/// 域名 iptables -m string 规则：编码、校验、命令生成。
library;

import '../models/models.dart';

/// DNS 标签 / HTTP Host / HTTPS SNI 的 string 匹配工具。
class DomainStringRules {
  DomainStringRules._();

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
  static String dnsHexString(String domain) {
    final s = normalize(domain);
    final buf = StringBuffer('|');
    for (final label in s.split('.')) {
      final bytes = label.codeUnits;
      buf.write(bytes.length.toRadixString(16).padLeft(2, '0'));
      for (final b in bytes) {
        buf.write(b.toRadixString(16).padLeft(2, '0'));
      }
    }
    buf.write('|');
    return buf.toString();
  }

  /// shell 安全转义双引号字符串。
  static String shellQuote(String s) => s.replaceAll('"', '\\"');

  /// 运行时封禁命令（幂等：先删再插）。
  static List<String> buildBlockCommands(DomainBlock t) {
    final domain = normalize(t.domain);
    final cmds = <String>[...buildUnblockCommands(t)];
    if (!t.enabled) return cmds;

    if (t.blockDns) {
      final hex = dnsHexString(domain);
      cmds.add(
        'iptables -I FORWARD 1 -p udp --dport 53 '
        '-m string --hex-string "$hex" --algo bm --to 65535 --icase -j DROP',
      );
      cmds.add(
        'iptables -I INPUT 1 -p udp --dport 53 '
        '-m string --hex-string "$hex" --algo bm --to 65535 --icase -j DROP',
      );
    }
    if (t.blockHttp) {
      for (final needle in httpMatchStrings(domain)) {
        final host = shellQuote(needle);
        cmds.add(
          'iptables -I FORWARD 1 -p tcp --dport 80 '
          '-m string --string "$host" --algo bm --icase -j DROP',
        );
      }
    }
    if (t.blockHttps) {
      final sni = shellQuote(domain);
      cmds.add(
        'iptables -I FORWARD 1 -p tcp --dport 443 '
        '-m string --string "$sni" --algo bm --to 512 -j DROP',
      );
    }
    return cmds;
  }

  /// HTTP Host 匹配串：apex + 子域。
  ///
  /// - `Host: baidu.com` → 精确本域
  /// - `.baidu.com` → `Host: www.baidu.com` / `a.b.baidu.com` 等子域
  static List<String> httpMatchStrings(String domain) {
    final d = normalize(domain);
    if (d.isEmpty) return const [];
    return ['Host: $d', '.$d'];
  }

  /// 运行时解封命令（按规格反复 -D）。
  static List<String> buildUnblockCommands(DomainBlock t) {
    final domain = normalize(t.domain);
    final cmds = <String>[];
    final hex = dnsHexString(domain);
    final sni = shellQuote(domain);

    // 无论当前勾选如何，解封时把该域名相关 string 规则清干净
    cmds.add(_purgeExact(
      'FORWARD',
      '-p udp --dport 53 -m string --hex-string "$hex" --algo bm --to 65535 --icase -j DROP',
    ));
    cmds.add(_purgeExact(
      'INPUT',
      '-p udp --dport 53 -m string --hex-string "$hex" --algo bm --to 65535 --icase -j DROP',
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
      '-p tcp --dport 443 -m string --string "$sni" --algo bm --to 512 -j DROP',
    ));
    return cmds;
  }

  static String _purgeExact(String chain, String spec) {
    return 'for _ in 1 2 3 4 5 6 7 8 9 10; do '
        'iptables -D $chain $spec 2>/dev/null || break; '
        'done; true';
  }

  /// 写入 /etc/firewall.user 的持久化行（不含块头尾）。
  static List<String> persistenceLines(DomainBlock t) {
    final domain = normalize(t.domain);
    final lines = <String>[];
    final note = t.note.trim().isEmpty ? '' : '  # ${t.note.trim()}';
    lines.add('# --- domain $domain$note');
    if (t.blockDns) {
      final hex = dnsHexString(domain);
      lines.add(
        'iptables -I FORWARD 1 -p udp --dport 53 '
        '-m string --hex-string "$hex" --algo bm --to 65535 --icase -j DROP',
      );
      lines.add(
        'iptables -I INPUT 1 -p udp --dport 53 '
        '-m string --hex-string "$hex" --algo bm --to 65535 --icase -j DROP',
      );
    }
    if (t.blockHttp) {
      for (final needle in httpMatchStrings(domain)) {
        final host = shellQuote(needle);
        lines.add(
          'iptables -I FORWARD 1 -p tcp --dport 80 '
          '-m string --string "$host" --algo bm --icase -j DROP',
        );
      }
    }
    if (t.blockHttps) {
      final sni = shellQuote(domain);
      lines.add(
        'iptables -I FORWARD 1 -p tcp --dport 443 '
        '-m string --string "$sni" --algo bm --to 512 -j DROP',
      );
    }
    return lines;
  }

  /// 文本是否含任意一条 HTTP 匹配串（单行清理用）。
  static bool textHasHttpNeedle(String text, String domain) {
    final d = normalize(domain);
    if (d.isEmpty) return false;
    final low = text.toLowerCase();
    for (final needle in httpMatchStrings(d)) {
      if (low.contains(needle.toLowerCase())) return true;
    }
    return false;
  }

  /// HTTP 通道是否完整（apex + 子域两条都在）。
  static bool textHasCompleteHttpRules(String text, String domain) {
    final d = normalize(domain);
    if (d.isEmpty) return false;
    final low = text.toLowerCase();
    for (final needle in httpMatchStrings(d)) {
      if (!low.contains(needle.toLowerCase())) return false;
    }
    return true;
  }

  /// 从规则 raw / firewall.user 文本判断某域名某类规则是否存在。
  static bool textHasDomainRule(String text, String domain, {required String kind}) {
    final d = normalize(domain);
    if (d.isEmpty) return false;
    switch (kind) {
      case 'dns':
        final hex = dnsHexString(d);
        // iptables -S / -L 输出可能带或不带两侧 |
        final bare = hex.substring(1, hex.length - 1);
        return text.contains(hex) || text.contains(bare);
      case 'http':
        // 单行清理：任一条 needle 命中即删；完整生效见 textHasCompleteHttpRules。
        return textHasHttpNeedle(text, d);
      case 'https':
        final re = RegExp(
          'dpt:443.*STRING match\\s+"?${RegExp.escape(d)}"?',
          caseSensitive: false,
        );
        if (re.hasMatch(text)) return true;
        return text.contains('--dport 443') &&
            text.contains('--string "$d"');
      default:
        return false;
    }
  }

  /// 运行时是否具备该类 string DROP。
  static bool livePresent(Snapshot snap, DomainBlock t, {required String kind}) {
    if (!t.enabled) return false;
    final joined = snap.rules.map((r) => '${r.chain} ${r.target} ${r.raw}').join('\n');
    if (kind == 'http') return textHasCompleteHttpRules(joined, t.domain);
    return textHasDomainRule(joined, t.domain, kind: kind);
  }

  /// 持久化文件是否含该类规则。
  static bool persisted(Snapshot snap, DomainBlock t, {required String kind}) {
    if (!t.enabled) return false;
    if (kind == 'http') return textHasCompleteHttpRules(snap.firewallUser, t.domain);
    return textHasDomainRule(snap.firewallUser, t.domain, kind: kind);
  }

  /// 该域名相关 string 规则命中包合计。
  static int hitPackets(Snapshot snap, DomainBlock t) {
    final d = normalize(t.domain);
    if (d.isEmpty) return 0;
    final hexBare = dnsHexString(d).replaceAll('|', '');
    var sum = 0;
    for (final r in snap.rules) {
      if (r.target != 'DROP') continue;
      final raw = r.raw;
      final low = raw.toLowerCase();
      final dnsHit = t.blockDns &&
          low.contains('udp') &&
          (low.contains('dpt:53') || low.contains('dport 53')) &&
          (raw.contains(hexBare) || raw.contains(dnsHexString(d)));
      final httpHit = t.blockHttp &&
          (low.contains('dpt:80') || low.contains('dport 80')) &&
          textHasHttpNeedle(raw, d);
      final httpsHit = t.blockHttps &&
          (low.contains('dpt:443') || low.contains('dport 443')) &&
          RegExp('STRING match\\s+"?${RegExp.escape(d)}"?', caseSensitive: false)
              .hasMatch(raw);
      if (dnsHit || httpHit || httpsHit) sum += r.packets;
    }
    return sum;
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
