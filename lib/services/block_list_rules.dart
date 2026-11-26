/// 封禁规则文件导入/导出（一行一个 IP；可选「IP 备注」）。
library;

import '../models/models.dart';

class BlockListRulesParseResult {
  const BlockListRulesParseResult({
    required this.targets,
    required this.invalidCount,
    required this.duplicateCount,
  });

  final List<BlockTarget> targets;
  final int invalidCount;
  final int duplicateCount;
}

class BlockListRules {
  /// 导出规则文本：注释头 + 一行一个目标。
  static String encode(Iterable<BlockTarget> targets) {
    final buf = StringBuffer()
      ..writeln('# 小米封禁管理 · 封禁规则')
      ..writeln('# 一行一个 IPv4；可选「IP 备注」')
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
    return buf.toString();
  }

  /// 解析规则文件：空行 / # 注释忽略；文件内重复去重。
  static BlockListRulesParseResult decode(String text) {
    final seen = <String>{};
    final targets = <BlockTarget>[];
    var invalid = 0;
    var dup = 0;

    for (final raw in text.split(RegExp(r'\r?\n'))) {
      var line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) continue;

      // 兼容逗号分隔：IP,备注
      if (line.contains(',') && !line.contains(' ')) {
        final parts = line.split(',');
        final ip = parts.first.trim();
        final note = parts.skip(1).join(',').trim();
        if (!_isIpv4(ip)) {
          invalid++;
          continue;
        }
        if (!seen.add(ip)) {
          dup++;
          continue;
        }
        targets.add(BlockTarget(ip: ip, note: note));
        continue;
      }

      final sp = line.split(RegExp(r'\s+'));
      final ip = sp.first.trim();
      if (!_isIpv4(ip)) {
        invalid++;
        continue;
      }
      if (!seen.add(ip)) {
        dup++;
        continue;
      }
      final note = sp.length > 1 ? sp.skip(1).join(' ').trim() : '';
      targets.add(BlockTarget(ip: ip, note: note));
    }

    return BlockListRulesParseResult(
      targets: targets,
      invalidCount: invalid,
      duplicateCount: dup,
    );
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
