/// 封禁命中差分监控：对比两次命中计数，产出增量事件与（节流后的）通知告警。
library;

/// 单次命中告警 / 日志条目源。
class HitAlert {
  const HitAlert({
    required this.ip,
    required this.delta,
    required this.total,
    this.note = '',
    this.rule = '',
  });

  final String ip;
  final int delta;
  final int total;
  final String note;

  /// 当时匹配的现网规则摘要，例如 `FORWARD#12 -s · FORWARD#13 -d`。
  final String rule;

  String get body {
    final notePart = note.trim().isEmpty ? '' : '（$note）';
    final rulePart = rule.trim().isEmpty ? '' : ' · $rule';
    return '$ip$notePart 新增 $delta 包，累计 $total$rulePart';
  }
}

/// [observe] 一次轮询的结果：全部增量用于本地日志，节流后的告警用于系统通知。
class HitObserveResult {
  const HitObserveResult({
    this.hits = const [],
    this.alerts = const [],
  });

  /// 本轮所有计数上升（写入本地命中日志）。
  final List<HitAlert> hits;

  /// 经 [HitMonitor.throttle] 过滤后的告警（系统通知 / 运行日志 `[HIT]`）。
  final List<HitAlert> alerts;

  static const empty = HitObserveResult();
}

/// 跟踪启用目标的 FORWARD DROP 命中包数。
///
/// - 首次 [observe] 只建立基线，不告警（避免连接时历史命中刷屏）
/// - 计数上升才记增量；清零/下降只更新基线
/// - 同一 IP 在 [throttle] 内最多产生一次 [HitObserveResult.alerts]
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

  /// [hits]：ip → 当前命中包数；[notes] 可选备注；[rules] 可选规则摘要。
  HitObserveResult observe(
    Map<String, int> hits, {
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
    final alerts = <HitAlert>[];

    for (final entry in hits.entries) {
      final ip = entry.key;
      final curr = entry.value;
      final prev = _baseline[ip] ?? 0;
      _baseline[ip] = curr;

      if (curr <= prev) continue;

      final alert = HitAlert(
        ip: ip,
        delta: curr - prev,
        total: curr,
        note: notes[ip] ?? '',
        rule: rules[ip] ?? '',
      );
      all.add(alert);

      final last = _lastNotifyAt[ip];
      if (last != null && now.difference(last) < throttle) continue;

      _lastNotifyAt[ip] = now;
      alerts.add(alert);
    }

    // 已不在监控列表的 IP 从基线剔除，避免残留
    _baseline.removeWhere((ip, _) => !hits.containsKey(ip));
    return HitObserveResult(hits: all, alerts: alerts);
  }
}
