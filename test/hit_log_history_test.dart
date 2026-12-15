import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xiaomi_router_firewall/services/hit_log_history.dart';
import 'package:xiaomi_router_firewall/services/hit_monitor.dart';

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
}
