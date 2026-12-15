import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/hit_monitor.dart';

void main() {
  test('首次 observe 只建基线不告警', () {
    final m = HitMonitor();
    expect(m.observe({'1.1.1.1': 10}).hits, isEmpty);
    expect(m.primed, isTrue);
  });

  test('计数增加产生增量并计算 delta', () {
    var now = DateTime(2026, 1, 1, 12, 0, 0);
    final m = HitMonitor(clock: () => now);
    m.observe({'1.1.1.1': 10, '2.2.2.2': 0});

    final r = m.observe({
      '1.1.1.1': 15,
      '2.2.2.2': 3,
    }, notes: {
      '2.2.2.2': '可疑设备',
    }, rules: {
      '1.1.1.1': 'FORWARD#3 -s · FORWARD#4 -d',
      '2.2.2.2': 'FORWARD#9 -s',
    });

    expect(r.hits, hasLength(2));
    expect(r.alerts, hasLength(2));
    expect(r.hits[0].ip, '1.1.1.1');
    expect(r.hits[0].delta, 5);
    expect(r.hits[0].total, 15);
    expect(r.hits[0].rule, 'FORWARD#3 -s · FORWARD#4 -d');
    expect(r.hits[1].ip, '2.2.2.2');
    expect(r.hits[1].delta, 3);
    expect(r.hits[1].body, contains('可疑设备'));
    expect(r.hits[1].body, contains('FORWARD#9'));
  });

  test('同 IP 在节流窗口内仍记 hits，alerts 只告警一次', () {
    var now = DateTime(2026, 1, 1, 12, 0, 0);
    final m = HitMonitor(
      throttle: const Duration(seconds: 30),
      clock: () => now,
    );
    m.observe({'1.1.1.1': 1});

    expect(m.observe({'1.1.1.1': 2}).alerts, hasLength(1));
    now = now.add(const Duration(seconds: 10));
    final mid = m.observe({'1.1.1.1': 5});
    expect(mid.hits, hasLength(1));
    expect(mid.hits.first.delta, 3);
    expect(mid.alerts, isEmpty); // 仍在 30s 内
    now = now.add(const Duration(seconds: 25));
    final again = m.observe({'1.1.1.1': 8});
    expect(again.hits, hasLength(1));
    expect(again.alerts, hasLength(1));
    expect(again.alerts.first.delta, 3);
  });

  test('计数清零或下降不告警，只更新基线', () {
    final m = HitMonitor();
    m.observe({'1.1.1.1': 20});
    expect(m.observe({'1.1.1.1': 0}).hits, isEmpty);
    expect(m.observe({'1.1.1.1': 2}).hits, hasLength(1)); // 从 0 → 2
  });

  test('reset 后需重新建基线', () {
    final m = HitMonitor();
    m.observe({'1.1.1.1': 1});
    expect(m.observe({'1.1.1.1': 2}).hits, hasLength(1));
    m.reset();
    expect(m.primed, isFalse);
    expect(m.observe({'1.1.1.1': 99}).hits, isEmpty);
  });
}
