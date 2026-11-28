/// 近 24 小时公网连通采样（按分钟桶）。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class WanUptimeHistory {
  static const _prefsKey = 'xrf.wan_uptime_v1';
  static const keep = Duration(hours: 24);
  static const bucket = Duration(minutes: 1);

  /// minuteEpoch -> online
  final Map<int, bool> _buckets = {};

  Map<int, bool> get buckets => Map.unmodifiable(_buckets);

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_prefsKey);
    _buckets.clear();
    if (raw == null || raw.isEmpty) return;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in map.entries) {
        final k = int.tryParse(e.key);
        if (k == null) continue;
        _buckets[k] = e.value == true || e.value == 1 || e.value == '1';
      }
      _prune();
    } catch (_) {
      _buckets.clear();
    }
  }

  Future<void> save() async {
    _prune();
    final sp = await SharedPreferences.getInstance();
    final out = <String, int>{
      for (final e in _buckets.entries) e.key.toString(): e.value ? 1 : 0,
    };
    await sp.setString(_prefsKey, jsonEncode(out));
  }

  void record(DateTime at, {required bool online}) {
    final key = at.millisecondsSinceEpoch ~/ bucket.inMilliseconds;
    // 同一分钟内：有一次 online 即记 online
    _buckets[key] = (_buckets[key] ?? false) || online;
    _prune(now: at);
  }

  void _prune({DateTime? now}) {
    final cutoff = (now ?? DateTime.now()).subtract(keep);
    final minKey = cutoff.millisecondsSinceEpoch ~/ bucket.inMilliseconds;
    _buckets.removeWhere((k, _) => k < minKey);
  }

  /// 最近 24h 的分钟序列（含尚未采样的空缺，用 null 表示未知）。
  List<bool?> series({DateTime? now}) {
    final end = now ?? DateTime.now();
    final start = end.subtract(keep);
    final startKey = start.millisecondsSinceEpoch ~/ bucket.inMilliseconds;
    final endKey = end.millisecondsSinceEpoch ~/ bucket.inMilliseconds;
    final out = <bool?>[];
    for (var k = startKey; k <= endKey; k++) {
      out.add(_buckets.containsKey(k) ? _buckets[k] : null);
    }
    return out;
  }

  /// 已采样分钟中 online 占比与时长。
  ({int onlineMinutes, int sampledMinutes, double ratio}) summary({DateTime? now}) {
    final s = series(now: now);
    var online = 0;
    var sampled = 0;
    for (final v in s) {
      if (v == null) continue;
      sampled++;
      if (v) online++;
    }
    final ratio = sampled == 0 ? 0.0 : online / sampled;
    return (onlineMinutes: online, sampledMinutes: sampled, ratio: ratio);
  }
}
