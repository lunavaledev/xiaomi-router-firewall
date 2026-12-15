/// 封禁命中本地日志（SharedPreferences 持久化）。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'hit_monitor.dart';

/// 单条命中记录。
class HitLogEntry {
  const HitLogEntry({
    required this.atMs,
    required this.target,
    required this.delta,
    required this.total,
    this.note = '',
    this.rule = '',
  });

  final int atMs;
  final String target;
  final int delta;
  final int total;
  final String note;

  /// 命中时匹配的现网规则摘要。
  final String rule;

  DateTime get at => DateTime.fromMillisecondsSinceEpoch(atMs);

  String get body {
    final notePart = note.trim().isEmpty ? '' : '（$note）';
    final rulePart = rule.trim().isEmpty ? '' : ' · $rule';
    return '$target$notePart 新增 $delta 包，累计 $total$rulePart';
  }

  factory HitLogEntry.fromAlert(HitAlert alert, {DateTime? at}) {
    final t = at ?? DateTime.now();
    return HitLogEntry(
      atMs: t.millisecondsSinceEpoch,
      target: alert.ip,
      delta: alert.delta,
      total: alert.total,
      note: alert.note,
      rule: alert.rule,
    );
  }
}

/// 本地命中日志：默认保留 14 天 / 最多 5000 条。
class HitLogHistory {
  static const _prefsKey = 'xrf.hit_log_v1';
  static const keep = Duration(days: 14);
  static const maxEntries = 5000;
  static const saveEvery = Duration(seconds: 15);

  final List<HitLogEntry> _entries = [];
  bool _dirty = false;
  DateTime? _lastSaveAt;

  List<HitLogEntry> get entries => List.unmodifiable(_entries);
  bool get isDirty => _dirty;
  int get length => _entries.length;

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    _entries.clear();
    final raw = sp.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      for (final item in list) {
        if (item is! List || item.length < 4) continue;
        final atMs = (item[0] as num?)?.toInt();
        final target = '${item[1] ?? ''}'.trim();
        final delta = (item[2] as num?)?.toInt();
        final total = (item[3] as num?)?.toInt();
        if (atMs == null || target.isEmpty || delta == null || total == null) {
          continue;
        }
        final note = item.length >= 5 ? '${item[4] ?? ''}' : '';
        final rule = item.length >= 6 ? '${item[5] ?? ''}' : '';
        _entries.add(
          HitLogEntry(
            atMs: atMs,
            target: target,
            delta: delta,
            total: total,
            note: note,
            rule: rule,
          ),
        );
      }
      _prune();
    } catch (_) {
      _entries.clear();
    }
  }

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
    final out = <List<Object>>[
      for (final e in _entries)
        [e.atMs, e.target, e.delta, e.total, e.note, e.rule],
    ];
    await sp.setString(_prefsKey, jsonEncode(out));
    _dirty = false;
    _lastSaveAt = now;
  }

  Future<void> flush() => save(force: true);

  /// 追加一批命中；返回新增条数。
  int recordAll(Iterable<HitAlert> alerts, {DateTime? at}) {
    final list = alerts.toList();
    if (list.isEmpty) return 0;
    final stamp = at ?? DateTime.now();
    for (final a in list) {
      _entries.add(HitLogEntry.fromAlert(a, at: stamp));
    }
    _dirty = true;
    _prune(now: stamp);
    return list.length;
  }

  Future<void> clear() async {
    _entries.clear();
    _dirty = true;
    await save(force: true);
  }

  /// 新→旧；[limit] 限制条数。
  List<HitLogEntry> recent({int? limit}) {
    if (_entries.isEmpty) return const [];
    final list = [..._entries].reversed.toList();
    if (limit == null || list.length <= limit) return list;
    return list.sublist(0, limit);
  }

  void _prune({DateTime? now}) {
    final cutoffMs =
        (now ?? DateTime.now()).subtract(keep).millisecondsSinceEpoch;
    _entries.removeWhere((e) => e.atMs < cutoffMs);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
  }
}
