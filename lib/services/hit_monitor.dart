/// 封禁命中差分监控：按规则维度对比计数，产出增量事件与（按目标节流的）通知告警。
library;

/// 单次命中告警 / 日志条目源。
class HitAlert {
  const HitAlert({
    required this.ip,
    required this.delta,
    required this.total,
    this.note = '',
    this.rule = '',
    this.srcIp = '',
    this.dstIp = '',
  });

  /// 封禁目标（IP 或域名），不是规则维度 key。
  final String ip;
  final int delta;
  final int total;
  final String note;

  /// 本轮上涨的规则人话标签，如 `源` / `目的` / `DNS`。
  final String rule;

  /// 报文源/目的（内核 LOG 路径才有）。
  final String srcIp;
  final String dstIp;

  String get body {
    final notePart = note.trim().isEmpty ? '' : '（$note）';
    final rulePart = rule.trim().isEmpty ? '' : ' · $rule';
    final pair = (srcIp.isEmpty && dstIp.isEmpty) ? '' : ' $srcIp → $dstIp';
    return '$ip$notePart$pair 新增 $delta 包，累计 $total$rulePart';
  }
}

/// 单条规则维度的当前包计数（用于差分归因）。
class HitRuleSample {
  const HitRuleSample({
    required this.key,
    required this.target,
    required this.rule,
    required this.packets,
    this.note = '',
  });

  /// 稳定键，如 `1.1.1.1|src` / `evil.com|HTTPS`。
  final String key;

  /// 列表展示用的目标。
  final String target;

  /// 人话规则标签。
  final String rule;

  final int packets;
  final String note;
}

/// [observe] 一次轮询的结果：全部增量用于本地日志，节流后的告警用于系统通知。
class HitObserveResult {
  const HitObserveResult({
    this.hits = const [],
    this.alerts = const [],
  });

  /// 本轮所有规则维度计数上升（写入本地命中日志，一条规则一行）。
  final List<HitAlert> hits;

  /// 经 [HitMonitor.throttle] 按**目标**过滤后的告警（系统通知 / 运行日志 `[HIT]`）。
  final List<HitAlert> alerts;

  static const empty = HitObserveResult();
}

/// 跟踪启用目标下各规则维度的命中包数。
///
/// - 首次 [observe] 只建立基线，不告警（避免连接时历史命中刷屏）
/// - 计数上升才记增量；清零/下降只更新基线
/// - 同一**目标**在 [throttle] 内最多产生一次 [HitObserveResult.alerts]
class HitMonitor {
  HitMonitor({
    this.throttle = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration throttle;
  final DateTime Function() _clock;

  final Map<String, int> _baseline = {};
  final Map<String, DateTime> _lastNotifyAt = {};
  bool primed = false;

  void reset() {
    _baseline.clear();
    _lastNotifyAt.clear();
    primed = false;
  }

  /// 便捷入口：直接喂 [HitRuleSample] 列表。
  HitObserveResult observeSamples(Iterable<HitRuleSample> samples) {
    final hits = <String, int>{};
    final targets = <String, String>{};
    final notes = <String, String>{};
    final rules = <String, String>{};
    for (final s in samples) {
      hits[s.key] = s.packets;
      targets[s.key] = s.target;
      if (s.note.trim().isNotEmpty) notes[s.key] = s.note.trim();
      if (s.rule.trim().isNotEmpty) rules[s.key] = s.rule.trim();
    }
    return observe(hits, targets: targets, notes: notes, rules: rules);
  }

  /// [hits]：规则维度 key → 当前命中包数。
  ///
  /// [targets]：key → 展示用目标（缺省则用 key）；通知节流按目标。
  /// [notes] / [rules]：按 key 取；亦兼容按目标取 note。
  HitObserveResult observe(
    Map<String, int> hits, {
    Map<String, String> targets = const {},
    Map<String, String> notes = const {},
    Map<String, String> rules = const {},
  }) {
    if (!primed) {
      _baseline
        ..clear()
        ..addAll(hits);
      primed = true;
      return HitObserveResult.empty;
    }

    final now = _clock();
    final all = <HitAlert>[];

    for (final entry in hits.entries) {
      final key = entry.key;
      final curr = entry.value;
      final prev = _baseline[key] ?? 0;
      _baseline[key] = curr;

      if (curr <= prev) continue;

      final target = (targets[key] ?? key).trim();
      final note = (notes[key] ?? notes[target] ?? '').trim();
      final rule = (rules[key] ?? '').trim();
      all.add(
        HitAlert(
          ip: target.isEmpty ? key : target,
          delta: curr - prev,
          total: curr,
          note: note,
          rule: rule,
        ),
      );
    }

    // 已不在监控列表的维度从基线剔除
    _baseline.removeWhere((key, _) => !hits.containsKey(key));

    // 通知：按目标聚合并节流（同目标多规则上涨合并成一条）
    final alerts = <HitAlert>[];
    final grouped = <String, List<HitAlert>>{};
    for (final a in all) {
      grouped.putIfAbsent(a.ip, () => []).add(a);
    }
    for (final entry in grouped.entries) {
      final target = entry.key;
      final last = _lastNotifyAt[target];
      if (last != null && now.difference(last) < throttle) continue;
      _lastNotifyAt[target] = now;

      final group = entry.value;
      if (group.length == 1) {
        alerts.add(group.first);
        continue;
      }
      final ruleParts = <String>[
        for (final a in group)
          if (a.rule.trim().isNotEmpty) a.rule.trim(),
      ];
      alerts.add(
        HitAlert(
          ip: target,
          delta: group.fold<int>(0, (s, a) => s + a.delta),
          total: group.fold<int>(0, (s, a) => s + a.total),
          note: group.map((a) => a.note).firstWhere((n) => n.trim().isNotEmpty,
              orElse: () => ''),
          rule: ruleParts.join(' · '),
        ),
      );
    }

    return HitObserveResult(hits: all, alerts: alerts);
  }
}
