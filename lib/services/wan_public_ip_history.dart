/// 近 30 天公网 IP 变化记录（仅在 IP 变化时追加）。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class WanPublicIpEvent {
  const WanPublicIpEvent({
    required this.atMs,
    required this.ip,
    this.previousIp = '',
  });

  final int atMs;
  final String ip;
  final String previousIp;

  DateTime get at => DateTime.fromMillisecondsSinceEpoch(atMs);
}

class WanPublicIpHistory {
  static const _prefsKey = 'xrf.wan_public_ip_v1';
  static const keep = Duration(days: 30);
  static const saveEvery = Duration(minutes: 1);

  final List<WanPublicIpEvent> _events = [];
  bool _dirty = false;
  DateTime? _lastSaveAt;

  List<WanPublicIpEvent> get events => List.unmodifiable(_events);
  bool get isDirty => _dirty;

  String get currentIp => _events.isEmpty ? '' : _events.last.ip;

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    _events.clear();
    final raw = sp.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      for (final item in list) {
        if (item is! List || item.length < 2) continue;
        final atMs = (item[0] as num?)?.toInt();
        final ip = '${item[1] ?? ''}'.trim();
        if (atMs == null || ip.isEmpty) continue;
        final previous = item.length >= 3 ? '${item[2] ?? ''}'.trim() : '';
        _events.add(WanPublicIpEvent(atMs: atMs, ip: ip, previousIp: previous));
      }
      _prune();
    } catch (_) {
      _events.clear();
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
      for (final e in _events) [e.atMs, e.ip, e.previousIp],
    ];
    await sp.setString(_prefsKey, jsonEncode(out));
    _dirty = false;
    _lastSaveAt = now;
  }

  Future<void> flush() => save(force: true);

  /// 若 [ip] 与当前不同则记录一次变化；返回是否发生了变化。
  bool record(DateTime at, String ip) {
    final next = ip.trim();
    if (next.isEmpty || !isIpv4(next) || isPrivateOrLocal(next)) return false;
    final prev = currentIp;
    if (prev == next) return false;
    _events.add(
      WanPublicIpEvent(
        atMs: at.millisecondsSinceEpoch,
        ip: next,
        previousIp: prev,
      ),
    );
    _dirty = true;
    _prune(now: at);
    return true;
  }

  /// 变化列表（新→旧）。
  List<WanPublicIpEvent> recentChanges({DateTime? now, int limit = 20}) {
    _prune(now: now);
    if (_events.isEmpty) return const [];
    final list = [..._events].reversed.toList();
    if (list.length <= limit) return list;
    return list.sublist(0, limit);
  }

  void _prune({DateTime? now}) {
    final cutoffMs =
        (now ?? DateTime.now()).subtract(keep).millisecondsSinceEpoch;
    _events.removeWhere((e) => e.atMs < cutoffMs);
  }

  static final _ipv4 = RegExp(
    r'^(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)$',
  );

  static bool isIpv4(String? ip) {
    if (ip == null) return false;
    return _ipv4.hasMatch(ip.trim());
  }

  /// 从路由器探测命令 stdout 中提取首个公网侧可用 IPv4。
  static String? parseProbeOutput(String raw) {
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final s = line.trim();
      if (!isIpv4(s)) continue;
      if (isPrivateOrLocal(s)) continue;
      return s;
    }
    // 有的工具会夹杂提示文字，再扫一遍整段。
    final m = RegExp(
      r'\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b',
    ).allMatches(raw);
    for (final hit in m) {
      final s = hit.group(0)!;
      if (!isPrivateOrLocal(s)) return s;
    }
    return null;
  }

  /// RFC1918 / 链路本地 / CGNAT / 环回等不应当作公网 IP。
  static bool isPrivateOrLocal(String ip) {
    if (!isIpv4(ip)) return true;
    final p = ip.split('.').map(int.parse).toList();
    final a = p[0];
    final b = p[1];
    if (a == 10) return true;
    if (a == 127) return true;
    if (a == 0) return true;
    if (a == 169 && b == 254) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
    if (a == 100 && b >= 64 && b <= 127) return true; // CGNAT
    if (a >= 224) return true;
    return false;
  }

  /// WAN 口 IP 若已是公网地址，可直接作为候选。
  static String? publicLookingIp(String? ip) {
    final s = ip?.trim() ?? '';
    if (!isIpv4(s) || isPrivateOrLocal(s)) return null;
    return s;
  }
}
