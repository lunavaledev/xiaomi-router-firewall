/// iptables LOG 命中：DROP 前打标，解析内核日志中的 SRC/DST。
library;

/// 与下发规则、轮询 grep 共用的前缀（iptables --log-prefix 宜短）。
const kHitLogPrefix = 'XRF:';

/// 构造「先 DROP 再在链首插 LOG」的两条命令（最终顺序：LOG → DROP）。
List<String> iptablesInsertDropWithLog({
  required String chain,
  required String match,
}) {
  final m = match.trim();
  return [
    'iptables -I $chain 1 $m -j DROP',
    'iptables -I $chain 1 $m -j LOG --log-prefix "$kHitLogPrefix"',
  ];
}

/// 按规格删除 LOG（含旧版限速形态，便于升级清理）。
String iptablesPurgeLog({
  required String chain,
  required String match,
}) {
  final m = match.trim();
  // 旧版曾带 -m limit；新版无 limit。两种都试删。
  const legacyLimit = '-m limit --limit 2/sec --limit-burst 5';
  return 'for _ in 1 2 3; do '
      'iptables -D $chain $m -j LOG --log-prefix "$kHitLogPrefix" '
      '2>/dev/null || true; '
      'iptables -D $chain $m $legacyLimit -j LOG --log-prefix "$kHitLogPrefix" '
      '2>/dev/null || true; '
      'done; true';
}

/// 解析含 [kHitLogPrefix] 的内核/logread 文本。
List<HitPacketEvent> parseHitPacketLog(String raw) {
  if (raw.trim().isEmpty) return const [];
  final out = <HitPacketEvent>[];
  final seen = <String>{};
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    if (!line.contains(kHitLogPrefix)) continue;
    final ev = parseHitPacketLine(line);
    if (ev == null) continue;
    if (!seen.add(ev.fingerprint)) continue;
    out.add(ev);
  }
  return out;
}

HitPacketEvent? parseHitPacketLine(String line) {
  if (!line.contains(kHitLogPrefix)) return null;
  final src = _field(line, 'SRC');
  final dst = _field(line, 'DST');
  if (src == null || dst == null) return null;
  if (!_isIpv4(src) || !_isIpv4(dst)) return null;
  return HitPacketEvent(
    srcIp: src,
    dstIp: dst,
    inIface: _field(line, 'IN') ?? '',
    outIface: _field(line, 'OUT') ?? '',
    proto: _field(line, 'PROTO') ?? '',
    spt: _field(line, 'SPT') ?? '',
    dpt: _field(line, 'DPT') ?? '',
    raw: line,
  );
}

/// 一条从内核日志解析出的封禁命中。
class HitPacketEvent {
  const HitPacketEvent({
    required this.srcIp,
    required this.dstIp,
    this.inIface = '',
    this.outIface = '',
    this.proto = '',
    this.spt = '',
    this.dpt = '',
    this.raw = '',
  });

  final String srcIp;
  final String dstIp;
  final String inIface;
  final String outIface;
  final String proto;
  final String spt;
  final String dpt;
  final String raw;

  /// 去重指纹（不含时间，短窗内同五元组只记一次）。
  String get fingerprint =>
      '$srcIp|$dstIp|$proto|$spt|$dpt|$inIface|$outIface';
}

String? _field(String line, String key) {
  final m = RegExp('\\b$key=(\\S+)').firstMatch(line);
  return m?.group(1);
}

final _ipv4 = RegExp(
  r'^(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)$',
);

bool _isIpv4(String s) => _ipv4.hasMatch(s.trim());

/// DPT → 域名通道标签（DNS / HTTP / HTTPS）；其它端口返回 null。
String? hitChannelFromDpt(String dpt) {
  switch (dpt.trim()) {
    case '53':
      return 'DNS';
    case '80':
      return 'HTTP';
    case '443':
      return 'HTTPS';
    default:
      return null;
  }
}

/// 会话内去重：同一指纹在当前滚动日志窗口内只上报一次。
///
/// 路由器侧用 `tail -n N` 拉日志时，时间窗去重会在过期后把仍在缓冲区里的旧行
/// 再次当成新命中，迅速刷爆本地日志；改为「仍出现在本轮解析结果中则记住」。
class HitPacketLogDeduper {
  HitPacketLogDeduper({this.window = const Duration(seconds: 3)});

  /// 兼容旧调用；实际以「是否仍在本轮事件集」为准，不再按时间过期。
  final Duration window;
  final Map<String, DateTime> _seen = {};

  void reset() => _seen.clear();

  /// 过滤出本轮新事件。
  List<HitPacketEvent> takeNew(
    Iterable<HitPacketEvent> events, {
    DateTime? now,
  }) {
    final t = now ?? DateTime.now();
    final list = List<HitPacketEvent>.of(events);
    final present = <String>{for (final e in list) e.fingerprint};
    // 已滚出 tail 窗口的指纹可遗忘，避免集合无限涨。
    _seen.removeWhere((fp, _) => !present.contains(fp));
    final out = <HitPacketEvent>[];
    for (final e in list) {
      if (_seen.containsKey(e.fingerprint)) continue;
      _seen[e.fingerprint] = t;
      out.add(e);
    }
    return out;
  }
}
