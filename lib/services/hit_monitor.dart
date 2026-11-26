/// 封禁命中差分监控：对比两次命中计数，产出需要弹系统通知的增量事件。
library;

/// 单次命中告警。
class HitAlert {
  const HitAlert({
    required this.ip,
    required this.delta,
    required this.total,
    this.note = '',
  });

  final String ip;
  final int delta;
  final int total;
  final String note;

  String get body {
    final notePart = note.trim().isEmpty ? '' : '（$note）';
    return '$ip$notePart 新增 $delta 包，累计 $total';
  }
}

/// 跟踪启用目标的 FORWARD DROP 命中包数。
///
/// - 首次 [observe] 只建立基线，不告警（避免连接时历史命中刷屏）
/// - 计数上升才告警；清零/下降只更新基线
/// - 同一 IP 在 [throttle] 内最多告警一次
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

  /// [hits]：ip → 当前命中包数；[notes] 可选备注，写入通知正文。
  List<HitAlert> observe(
    Map<String, int> hits, {
    Map<String, String> notes = const {},
  }) {
    if (!primed) {
      _baseline
        ..clear()
        ..addAll(hits);
      primed = true;
      return const [];
    }

    final now = _clock();
    final alerts = <HitAlert>[];

    for (final entry in hits.entries) {
      final ip = entry.key;
      final curr = entry.value;
      final prev = _baseline[ip] ?? 0;
      _baseline[ip] = curr;

      if (curr <= prev) continue;

      final last = _lastNotifyAt[ip];
      if (last != null && now.difference(last) < throttle) continue;

      _lastNotifyAt[ip] = now;
      alerts.add(
        HitAlert(
          ip: ip,
          delta: curr - prev,
          total: curr,
          note: notes[ip] ?? '',
        ),
      );
    }

    // 已不在监控列表的 IP 从基线剔除，避免残留
    _baseline.removeWhere((ip, _) => !hits.containsKey(ip));
    return alerts;
  }
}
