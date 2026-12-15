import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaomi_router_firewall/services/hit_log_history.dart';
import 'package:xiaomi_router_firewall/services/hit_monitor.dart';
import 'package:xiaomi_router_firewall/services/hit_packet_log.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('recordAll 追加并 recent 新到旧', () {
    final h = HitLogHistory();
    final at = DateTime.now();
    h.recordAll([
      const HitAlert(ip: '1.1.1.1', delta: 2, total: 10, note: 'a'),
      const HitAlert(ip: 'evil.com', delta: 1, total: 3),
    ], at: at);

    final recent = h.recent();
    expect(recent, hasLength(2));
    expect(recent.first.target, 'evil.com');
    expect(recent.last.target, '1.1.1.1');
    expect(recent.last.note, 'a');
  });

  test('load/save 往返', () async {
    final h = HitLogHistory();
    h.recordAll([
      const HitAlert(
        ip: '8.8.8.8',
        delta: 4,
        total: 40,
        rule: 'FORWARD#12 -s',
      ),
    ], at: DateTime.now());
    await h.flush();

    final h2 = HitLogHistory();
    await h2.load();
    expect(h2.length, 1);
    expect(h2.entries.single.target, '8.8.8.8');
    expect(h2.entries.single.delta, 4);
    expect(h2.entries.single.total, 40);
    expect(h2.entries.single.rule, 'FORWARD#12 -s');
    expect(h2.entries.single.srcIp, '');
  });

  test('recordPackets 保存来源/目的', () async {
    final h = HitLogHistory();
    h.recordPackets([
      HitLogEntry.fromPacket(
        event: const HitPacketEvent(srcIp: '10.0.0.1', dstIp: '8.8.8.8'),
        target: '8.8.8.8',
        rule: '目的',
      ),
    ]);
    await h.flush();
    final h2 = HitLogHistory();
    await h2.load();
    expect(h2.entries.single.srcIp, '10.0.0.1');
    expect(h2.entries.single.dstIp, '8.8.8.8');
    expect(h2.entries.single.rule, '目的');
  });

  test('recordPackets 短窗合并同键命中', () {
    final h = HitLogHistory();
    final at = DateTime(2026, 12, 15, 12, 0, 0);
    const ev = HitPacketEvent(srcIp: '10.0.0.1', dstIp: '8.8.8.8', dpt: '53');
    h.recordPackets([
      HitLogEntry.fromPacket(
        event: ev,
        target: 'evil.com',
        rule: 'DNS',
        at: at,
      ),
      HitLogEntry.fromPacket(
        event: ev,
        target: 'evil.com',
        rule: 'DNS',
        at: at.add(const Duration(seconds: 1)),
      ),
      HitLogEntry.fromPacket(
        event: ev,
        target: 'evil.com',
        rule: 'DNS',
        at: at.add(const Duration(seconds: 2)),
      ),
    ], at: at.add(const Duration(seconds: 2)));
    expect(h.length, 1);
    expect(h.entries.single.delta, 3);
    expect(h.entries.single.rule, 'DNS');
    expect(h.entries.single.target, 'evil.com');
  });

  test('clear 清空并落盘', () async {
    final h = HitLogHistory();
    h.recordAll([
      const HitAlert(ip: '1.1.1.1', delta: 1, total: 1),
    ]);
    await h.flush();
    await h.clear();

    final h2 = HitLogHistory();
    await h2.load();
    expect(h2.length, 0);
  });

  test('formatHitLogTime 当天只显示时分秒', () {
    final now = DateTime(2026, 12, 15, 10, 0, 0);
    final same = DateTime(2026, 12, 15, 9, 19, 7);
    final other = DateTime(2026, 12, 14, 23, 1, 2);
    expect(formatHitLogTime(same, now: now), '09:19:07');
    expect(formatHitLogTime(other, now: now), '12-14 23:01:02');
  });

  test('displayHitRule 旧串映射为人话', () {
    expect(displayHitRule('FORWARD#12 -s · FORWARD#13 -d'), '源 · 目的');
    expect(displayHitRule('FORWARD#9 -s'), '源');
    expect(displayHitRule('FORWARD#20 DNS · FORWARD#22 HTTPS'), 'DNS · HTTPS');
    expect(displayHitRule('源'), '源');
    expect(displayHitRule(''), '');
  });

  test('HitLogEntry.ruleLabel 兼容旧数据', () {
    const e = HitLogEntry(
      atMs: 0,
      target: '1.1.1.1',
      delta: 1,
      total: 1,
      rule: 'FORWARD#1 -d',
    );
    expect(e.ruleLabel, '目的');
  });
}
