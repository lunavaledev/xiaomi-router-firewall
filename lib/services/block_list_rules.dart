/// 封禁规则文件导入/导出（IP + 域名；可选备注与域名通道）。
library;

import '../models/models.dart';
import 'domain_string_rules.dart';

class BlockListRulesParseResult {
  const BlockListRulesParseResult({
    required this.targets,
    required this.domains,
    required this.invalidCount,
    required this.duplicateCount,
  });

  final List<BlockTarget> targets;
  final List<DomainBlock> domains;
  final int invalidCount;
  final int duplicateCount;
}

class BlockListRules {
  static const _flagDns = 'dns';
  static const _flagHttp = 'http';
  static const _flagHttps = 'https';
  static const _flagExact = 'exact';
  static const _flagLoose = 'loose';

  /// 导出规则文本：注释头 + IP 行 + 域名行。
  static String encode(
    Iterable<BlockTarget> targets, {
    Iterable<DomainBlock> domains = const [],
  }) {
    final buf = StringBuffer()
      ..writeln('# Xiaomi Firewall Manager · 封禁规则')
      ..writeln('# IP：一行一个 IPv4；可选「IP 备注」')
      ..writeln('# 域名：domain 名称 [dns] [http] [https] [exact|loose] [备注]')
      ..writeln('#       exact=精准本域；loose/省略=含子域（默认）')
      ..writeln('#       也可直接写合法域名；未写通道时默认三通道全开')
      ..writeln();

    for (final t in targets) {
      final ip = t.ip.trim();
      if (ip.isEmpty) continue;
      final note = t.note.trim();
      if (note.isEmpty) {
        buf.writeln(ip);
      } else {
        buf.writeln('$ip $note');
      }
    }

    for (final d in domains) {
      final name = DomainStringRules.normalize(d.domain);
      if (name.isEmpty) continue;
      final flags = <String>[
        if (d.blockDns) _flagDns,
        if (d.blockHttp) _flagHttp,
        if (d.blockHttps) _flagHttps,
        if (d.matchMode == DomainMatchMode.exact) _flagExact,
      ];
      final note = d.note.trim();
      final parts = <String>['domain', name, ...flags, if (note.isNotEmpty) note];
      buf.writeln(parts.join(' '));
    }

    return buf.toString();
  }

  /// 解析规则文件：空行 / # 注释忽略；文件内重复去重。
  static BlockListRulesParseResult decode(String text) {
    final seenIp = <String>{};
    final seenDomain = <String>{};
    final targets = <BlockTarget>[];
    final domains = <DomainBlock>[];
    var invalid = 0;
    var dup = 0;

    for (final raw in text.split(RegExp(r'\r?\n'))) {
      var line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) continue;

      // 兼容逗号分隔：IP,备注
      if (line.contains(',') && !line.contains(' ') && !_looksLikeDomainLine(line)) {
        final parts = line.split(',');
        final ip = parts.first.trim();
        final note = parts.skip(1).join(',').trim();
        if (!_isIpv4(ip)) {
          invalid++;
          continue;
        }
        if (!seenIp.add(ip)) {
          dup++;
          continue;
        }
        targets.add(BlockTarget(ip: ip, note: note));
        continue;
      }

      final sp = line.split(RegExp(r'\s+'));
      final head = sp.first.trim();

      // 显式域名行：domain example.com [dns http https] [note...]
      if (head.toLowerCase() == 'domain') {
        if (sp.length < 2) {
          invalid++;
          continue;
        }
        final parsed = _parseDomainTokens(sp.skip(1).toList());
        if (parsed == null) {
          invalid++;
          continue;
        }
        if (!seenDomain.add(parsed.domain)) {
          dup++;
          continue;
        }
        domains.add(parsed);
        continue;
      }

      // IPv4
      if (_isIpv4(head)) {
        if (!seenIp.add(head)) {
          dup++;
          continue;
        }
        final note = sp.length > 1 ? sp.skip(1).join(' ').trim() : '';
        targets.add(BlockTarget(ip: head, note: note));
        continue;
      }

      // 裸域名（可带通道标志与备注）
      if (DomainStringRules.isValidDomain(head)) {
        final parsed = _parseDomainTokens(sp);
        if (parsed == null) {
          invalid++;
          continue;
        }
        if (!seenDomain.add(parsed.domain)) {
          dup++;
          continue;
        }
        domains.add(parsed);
        continue;
      }

      invalid++;
    }

    return BlockListRulesParseResult(
      targets: targets,
      domains: domains,
      invalidCount: invalid,
      duplicateCount: dup,
    );
  }

  /// 从「域名 [flags...] [note...]」解析 DomainBlock。
  ///
  /// 若出现任一 dns/http/https 标志，仅启用写出的通道；
  /// 若完全没有通道标志，默认三通道全开（便于手写简表）。
  /// `exact` / `loose` 为匹配方式，不计入通道标志。
  static DomainBlock? _parseDomainTokens(List<String> tokens) {
    if (tokens.isEmpty) return null;
    final name = DomainStringRules.normalize(tokens.first);
    if (!DomainStringRules.isValidDomain(name)) return null;

    var sawChannel = false;
    var dns = false;
    var http = false;
    var https = false;
    var matchMode = DomainMatchMode.loose;
    final noteParts = <String>[];

    bool isChannel(String p) =>
        p == _flagDns || p == _flagHttp || p == _flagHttps;
    bool isMode(String p) => p == _flagExact || p == _flagLoose;

    for (final raw in tokens.skip(1)) {
      final t = raw.trim().toLowerCase();
      if (t == _flagDns) {
        sawChannel = true;
        dns = true;
        continue;
      }
      if (t == _flagHttp) {
        sawChannel = true;
        http = true;
        continue;
      }
      if (t == _flagHttps) {
        sawChannel = true;
        https = true;
        continue;
      }
      if (t == _flagExact) {
        matchMode = DomainMatchMode.exact;
        continue;
      }
      if (t == _flagLoose) {
        matchMode = DomainMatchMode.loose;
        continue;
      }
      // 逗号粘连：dns,http,https,exact
      if (t.contains(',') &&
          t.split(',').every((p) => p.isEmpty || isChannel(p) || isMode(p))) {
        for (final p in t.split(',')) {
          if (p.isEmpty) continue;
          if (isChannel(p)) sawChannel = true;
          if (p == _flagDns) dns = true;
          if (p == _flagHttp) http = true;
          if (p == _flagHttps) https = true;
          if (p == _flagExact) matchMode = DomainMatchMode.exact;
          if (p == _flagLoose) matchMode = DomainMatchMode.loose;
        }
        continue;
      }
      noteParts.add(raw.trim());
    }

    return DomainBlock(
      domain: name,
      note: noteParts.join(' ').trim(),
      blockDns: sawChannel ? dns : true,
      blockHttp: sawChannel ? http : true,
      blockHttps: sawChannel ? https : true,
      matchMode: matchMode,
    );
  }

  static bool _looksLikeDomainLine(String line) {
    final head = line.split(RegExp(r'[\s,]')).first.trim().toLowerCase();
    return head == 'domain' || DomainStringRules.isValidDomain(head);
  }

  static bool _isIpv4(String v) {
    final parts = v.trim().split('.');
    if (parts.length != 4) return false;
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return false;
    }
    return true;
  }
}
