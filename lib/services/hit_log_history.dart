/// 封禁命中本地日志（SharedPreferences 持久化）。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'hit_monitor.dart';
import 'hit_packet_log.dart';

/// 命中日志时间：当天 `HH:mm:ss`，跨天 `MM-dd HH:mm:ss`。
String formatHitLogTime(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final sameDay =
      at.year == n.year && at.month == n.month && at.day == n.day;
  final hms =
      '${_pad2(at.hour)}:${_pad2(at.minute)}:${_pad2(at.second)}';
  if (sameDay) return hms;
  return '${_pad2(at.month)}-${_pad2(at.day)} $hms';
}

/// 旧规则摘要 → 人话标签；已是新人话则原样返回。
String displayHitRule(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return '';
  if (!s.contains('FORWARD#') && !s.contains('-s') && !s.contains('-d')) {
    return s;
  }
  final labels = <String>[];
  final seen = <String>{};
  void add(String label) {
    if (seen.add(label)) labels.add(label);
  }

  for (final part in s.split('·')) {
    final p = part.trim().toLowerCase();
    if (p.isEmpty) continue;
    if (p.contains('dns')) {
      add('DNS');
      continue;
    }
    if (p.contains('https')) {
      add('HTTPS');
      continue;
    }
    if (p.contains('http')) {
      add('HTTP');
      continue;
    }
    final hasS = RegExp(r'(^|\s)-s(\s|$)').hasMatch(p) || p.contains('-s/-d');
    final hasD = RegExp(r'(^|\s)-d(\s|$)').hasMatch(p) || p.contains('-s/-d');
    if (hasS && hasD) {
      add('源+目的');
    } else if (hasS) {
      add('源');
    } else if (hasD) {
      add('目的');
    }
  }
  return labels.isEmpty ? s : labels.join(' · ');
}

String _pad2(int v) => v.toString().padLeft(2, '0');

/// 单条命中记录。
class HitLogEntry {
  const HitLogEntry({
    required this.atMs,
    required this.target,
    required this.delta,
    required this.total,
    this.note = '',
    this.rule = '',
    this.srcIp = '',
    this.dstIp = '',
  });

  final int atMs;
  final String target;
  final int delta;
  final int total;
  final String note;

  /// 本轮上涨规则的人话标签（旧数据可能仍是 FORWARD#…）。
  final String rule;

  /// 报文源 IP（来自内核 LOG）。
  final String srcIp;

  /// 报文目的 IP（来自内核 LOG）。
  final String dstIp;

  DateTime get at => DateTime.fromMillisecondsSinceEpoch(atMs);

  /// 展示用规则（兼容旧串）。
  String get ruleLabel => displayHitRule(rule);

  String get body {
    final notePart = note.trim().isEmpty ? '' : '（$note）';
    final label = ruleLabel;
    final rulePart = label.isEmpty ? '' : ' · $label';
    final pair = (srcIp.isEmpty && dstIp.isEmpty)
        ? ''
        : ' $srcIp → $dstIp';
    return '$target$notePart$pair 新增 $delta 包，累计 $total$rulePart';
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
      srcIp: alert.srcIp,
      dstIp: alert.dstIp,
    );
  }

  factory HitLogEntry.fromPacket({
    required HitPacketEvent event,
    required String target,
    required String rule,
    String note = '',
    DateTime? at,
  }) {
    final t = at ?? DateTime.now();
    return HitLogEntry(
      atMs: t.millisecondsSinceEpoch,
      target: target,
      delta: 1,
      total: 1,
      note: note,
      rule: rule,
      srcIp: event.srcIp,
      dstIp: event.dstIp,
    );
  }
}

/// 本地命中日志：默认保留 14 天 / 最多 2000 条；同目标短窗合并。
class HitLogHistory {
  static const _prefsKey = 'xrf.hit_log_v2';
  static const _legacyPrefsKey = 'xrf.hit_log_v1';
  static const keep = Duration(days: 14);
  static const maxEntries = 2000;
  static const saveEvery = Duration(seconds: 15);

  /// 同目标 + 规则 + SRC/DST 在此窗口内合并为一条（累加 delta），减轻刷屏。
  static const aggregateWindow = Duration(seconds: 5);

  final List<HitLogEntry> _entries = [];
  bool _dirty = false;
  DateTime? _lastSaveAt;

  List<HitLogEntry> get entries => List.unmodifiable(_entries);
  bool get isDirty => _dirty;
  int get length => _entries.length;

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    _entries.clear();
    final raw = sp.getString(_prefsKey) ?? sp.getString(_legacyPrefsKey);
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
        final srcIp = item.length >= 7 ? '${item[6] ?? ''}'.trim() : '';
        final dstIp = item.length >= 8 ? '${item[7] ?? ''}'.trim() : '';
        _entries.add(
          HitLogEntry(
            atMs: atMs,
            target: target,
            delta: delta,
            total: total,
            note: note,
            rule: rule,
            srcIp: srcIp,
            dstIp: dstIp,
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
        [e.atMs, e.target, e.delta, e.total, e.note, e.rule, e.srcIp, e.dstIp],
    ];
    await sp.setString(_prefsKey, jsonEncode(out));
    _dirty = false;
    _lastSaveAt = now;
  }

  Future<void> flush() => save(force: true);

  /// 追加一批计数差分命中；返回新增条数。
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

  /// 追加内核 LOG 解析出的命中（带来源/目的 IP）。
  ///
  /// 同 [target]/[rule]/[srcIp]/[dstIp] 在 [aggregateWindow] 内合并，只涨 delta。
  int recordPackets(Iterable<HitLogEntry> entries, {DateTime? at}) {
    final list = entries.toList();
    if (list.isEmpty) return 0;
    final stamp = at ?? DateTime.now();
    final stampMs = stamp.millisecondsSinceEpoch;
    var added = 0;
    for (final e in list) {
      final next = e.atMs == 0
          ? HitLogEntry(
              atMs: stampMs,
              target: e.target,
              delta: e.delta,
              total: e.total,
              note: e.note,
              rule: e.rule,
              srcIp: e.srcIp,
              dstIp: e.dstIp,
            )
          : e;
      final mergeAt = _findAggregateIndex(next, stampMs);
      if (mergeAt != null) {
        final old = _entries[mergeAt];
        _entries[mergeAt] = HitLogEntry(
          atMs: stampMs,
          target: old.target,
          delta: old.delta + next.delta,
          total: old.total + next.delta,
          note: old.note.trim().isNotEmpty ? old.note : next.note,
          rule: old.rule.trim().isNotEmpty ? old.rule : next.rule,
          srcIp: old.srcIp,
          dstIp: old.dstIp,
        );
      } else {
        _entries.add(next);
        added++;
      }
    }
    _dirty = true;
    _prune(now: stamp);
    return added;
  }

  /// 从尾部找可合并条目（同键且未超出聚合窗）。
  int? _findAggregateIndex(HitLogEntry next, int stampMs) {
    final windowMs = aggregateWindow.inMilliseconds;
    for (var i = _entries.length - 1; i >= 0; i--) {
      final old = _entries[i];
      if (stampMs - old.atMs > windowMs) break;
      if (old.target == next.target &&
          old.rule == next.rule &&
          old.srcIp == next.srcIp &&
          old.dstIp == next.dstIp) {
        return i;
      }
    }
    return null;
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
