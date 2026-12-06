/// 近 24 小时公网连通采样（逐条保留，不合并）。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class WanUptimeSample {
  const WanUptimeSample({required this.atMs, required this.online});

  final int atMs;
  final bool online;

  DateTime get at => DateTime.fromMillisecondsSinceEpoch(atMs);
}

class WanUptimeHistory {
  static const _prefsKey = 'xrf.wan_uptime_v2';
  static const _legacyPrefsKey = 'xrf.wan_uptime_v1';
  static const keep = Duration(hours: 24);

  /// 探测间隔上限：用于把相邻采样间距折成在线时长。
  static const _maxSampleGap = Duration(seconds: 30);

  /// 落盘节流：内存照常逐条记；平时少写，关闭时 force flush。
  static const saveEvery = Duration(minutes: 5);

  final List<WanUptimeSample> _samples = [];
  bool _dirty = false;
  DateTime? _lastSaveAt;

  List<WanUptimeSample> get samples => List.unmodifiable(_samples);
  bool get isDirty => _dirty;

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    _samples.clear();
    final raw = sp.getString(_prefsKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final item in list) {
          if (item is! List || item.length < 2) continue;
          final atMs = (item[0] as num?)?.toInt();
          if (atMs == null) continue;
          final online = item[1] == true || item[1] == 1 || item[1] == '1';
          _samples.add(WanUptimeSample(atMs: atMs, online: online));
        }
        _prune();
        return;
      } catch (_) {
        _samples.clear();
      }
    }

    // 兼容旧分钟桶：每条桶展开为一次采样，随后按 v2 重写。
    final legacy = sp.getString(_legacyPrefsKey);
    if (legacy == null || legacy.isEmpty) return;
    try {
      final map = jsonDecode(legacy) as Map<String, dynamic>;
      for (final e in map.entries) {
        final minuteKey = int.tryParse(e.key);
        if (minuteKey == null) continue;
        final online = e.value == true || e.value == 1 || e.value == '1';
        _samples.add(
          WanUptimeSample(
            atMs: minuteKey * Duration.millisecondsPerMinute,
            online: online,
          ),
        );
      }
      _samples.sort((a, b) => a.atMs.compareTo(b.atMs));
      _prune();
      _dirty = true;
      await save(force: true);
      await sp.remove(_legacyPrefsKey);
    } catch (_) {
      _samples.clear();
    }
  }

  /// [force] 为 true 时忽略节流（断开/退出前刷盘）。
  Future<void> save({bool force = false}) async {
    if (!_dirty && !force) return;
    final now = DateTime.now();
    if (!force &&
        _lastSaveAt != null &&
        now.difference(_lastSaveAt!) < saveEvery) {
      return;
    }
    _prune(now: now);
    final sp = await SharedPreferences.getInstance();
    final out = <List<int>>[
      for (final s in _samples) [s.atMs, s.online ? 1 : 0],
    ];
    await sp.setString(_prefsKey, jsonEncode(out));
    _dirty = false;
    _lastSaveAt = now;
  }

  Future<void> flush() => save(force: true);

  void record(DateTime at, {required bool online}) {
    _samples.add(
      WanUptimeSample(atMs: at.millisecondsSinceEpoch, online: online),
    );
    _dirty = true;
    _prune(now: at);
  }

  void _prune({DateTime? now}) {
    final cutoffMs =
        (now ?? DateTime.now()).subtract(keep).millisecondsSinceEpoch;
    _samples.removeWhere((s) => s.atMs < cutoffMs);
  }

  /// 近 24h 全部采样序列（按时间顺序；空缺不补点）。
  List<bool?> series({DateTime? now}) {
    _prune(now: now);
    return [for (final s in _samples) s.online];
  }

  /// 图表横轴标签（与 [series] 一一对应）。
  List<DateTime> seriesTimes({DateTime? now}) {
    _prune(now: now);
    return [for (final s in _samples) s.at];
  }

  /// 近 24h 掉线段（连续无网采样合并；忽略单点毛刺可在 UI 侧再滤）。
  List<({DateTime start, DateTime end, int samples})> outages({DateTime? now}) {
    _prune(now: now);
    if (_samples.isEmpty) return const [];
    final out = <({DateTime start, DateTime end, int samples})>[];
    DateTime? start;
    DateTime? end;
    var count = 0;
    void flush() {
      if (start == null || end == null || count <= 0) return;
      out.add((start: start!, end: end!, samples: count));
      start = null;
      end = null;
      count = 0;
    }

    for (final s in _samples) {
      if (!s.online) {
        start ??= s.at;
        end = s.at;
        count++;
      } else {
        flush();
      }
    }
    flush();
    return out;
  }

  /// 按相邻采样间距估算在线时长与占比。
  ({
    int onlineMinutes,
    int sampledMinutes,
    int onlineSamples,
    int sampledCount,
    double ratio,
  }) summary({DateTime? now}) {
    _prune(now: now);
    if (_samples.isEmpty) {
      return (
        onlineMinutes: 0,
        sampledMinutes: 0,
        onlineSamples: 0,
        sampledCount: 0,
        ratio: 0.0,
      );
    }

    var onlineMs = 0;
    var sampledMs = 0;
    var onlineSamples = 0;
    for (var i = 0; i < _samples.length; i++) {
      final s = _samples[i];
      if (s.online) onlineSamples++;
      final nextMs = i + 1 < _samples.length
          ? _samples[i + 1].atMs
          : (now ?? DateTime.now()).millisecondsSinceEpoch;
      var gap = nextMs - s.atMs;
      if (gap < 0) gap = 0;
      if (gap > _maxSampleGap.inMilliseconds) {
        gap = _maxSampleGap.inMilliseconds;
      }
      sampledMs += gap;
      if (s.online) onlineMs += gap;
    }

    final sampledMinutes = (sampledMs / Duration.millisecondsPerMinute).round();
    final onlineMinutes = (onlineMs / Duration.millisecondsPerMinute).round();
    final ratio = sampledMs == 0 ? 0.0 : onlineMs / sampledMs;
    return (
      onlineMinutes: onlineMinutes,
      sampledMinutes: sampledMinutes,
      onlineSamples: onlineSamples,
      sampledCount: _samples.length,
      ratio: ratio,
    );
  }
}
