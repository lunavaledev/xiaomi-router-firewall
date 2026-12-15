import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/hit_monitor.dart';

void main() {
  test('首次 observe 只建基线不告警', () {
    final m = HitMonitor();
    expect(m.observe({'1.1.1.1|src': 10}).hits, isEmpty);
    expect(m.primed, isTrue);
  });

  test('按规则维度差分：仅 src 上涨只产出源', () {
    final m = HitMonitor();
    m.observeSamples([
      const HitRuleSample(
        key: '1.1.1.1|src',
        target: '1.1.1.1',
        rule: '源',
        packets: 10,
      ),
      const HitRuleSample(
        key: '1.1.1.1|dst',
        target: '1.1.1.1',
        rule: '目的',
        packets: 5,
      ),
    ]);

    final r = m.observeSamples([
      const HitRuleSample(
        key: '1.1.1.1|src',
        target: '1.1.1.1',
        rule: '源',
        packets: 15,
        note: '设备A',
      ),
      const HitRuleSample(
        key: '1.1.1.1|dst',
        target: '1.1.1.1',
        rule: '目的',
        packets: 5,
      ),
    ]);

    expect(r.hits, hasLength(1));
    expect(r.hits.single.ip, '1.1.1.1');
    expect(r.hits.single.rule, '源');
    expect(r.hits.single.delta, 5);
    expect(r.hits.single.total, 15);
    expect(r.hits.single.note, '设备A');
    expect(r.alerts, hasLength(1));
    expect(r.alerts.single.rule, '源');
  });

  test('同目标多规则同时上涨：日志两条，通知合并一条', () {
    final m = HitMonitor();
    m.observeSamples([
      const HitRuleSample(
        key: '1.1.1.1|src',
        target: '1.1.1.1',
        rule: '源',
        packets: 1,
      ),
      const HitRuleSample(
        key: '1.1.1.1|dst',
        target: '1.1.1.1',
        rule: '目的',
        packets: 1,
      ),
    ]);

    final r = m.observeSamples([
      const HitRuleSample(
        key: '1.1.1.1|src',
        target: '1.1.1.1',
        rule: '源',
        packets: 3,
      ),
      const HitRuleSample(
        key: '1.1.1.1|dst',
        target: '1.1.1.1',
        rule: '目的',
        packets: 4,
      ),
    ]);

    expect(r.hits, hasLength(2));
    expect(r.hits.map((e) => e.rule).toList(), ['源', '目的']);
    expect(r.alerts, hasLength(1));
    expect(r.alerts.single.delta, 5); // 2 + 3
    expect(r.alerts.single.rule, '源 · 目的');
  });

  test('域名仅 HTTPS 上涨只记 HTTPS', () {
    final m = HitMonitor();
    m.observeSamples([
      const HitRuleSample(
        key: 'evil.com|DNS',
        target: 'evil.com',
        rule: 'DNS',
        packets: 2,
      ),
      const HitRuleSample(
        key: 'evil.com|HTTPS',
        target: 'evil.com',
        rule: 'HTTPS',
        packets: 0,
      ),
    ]);

    final r = m.observeSamples([
      const HitRuleSample(
        key: 'evil.com|DNS',
        target: 'evil.com',
        rule: 'DNS',
        packets: 2,
      ),
      const HitRuleSample(
        key: 'evil.com|HTTPS',
        target: 'evil.com',
        rule: 'HTTPS',
        packets: 7,
      ),
    ]);

    expect(r.hits, hasLength(1));
    expect(r.hits.single.rule, 'HTTPS');
    expect(r.hits.single.delta, 7);
  });

  test('同目标在节流窗口内仍记 hits，alerts 只告警一次', () {
    var now = DateTime(2026, 1, 1, 12, 0, 0);
    final m = HitMonitor(
      throttle: const Duration(seconds: 30),
      clock: () => now,
    );
    m.observeSamples([
      const HitRuleSample(
        key: '1.1.1.1|src',
        target: '1.1.1.1',
        rule: '源',
        packets: 1,
      ),
    ]);

    expect(
      m
          .observeSamples([
            const HitRuleSample(
              key: '1.1.1.1|src',
              target: '1.1.1.1',
              rule: '源',
              packets: 2,
            ),
          ])
          .alerts,
      hasLength(1),
    );

    now = now.add(const Duration(seconds: 10));
    final mid = m.observeSamples([
      const HitRuleSample(
        key: '1.1.1.1|dst',
        target: '1.1.1.1',
        rule: '目的',
        packets: 5,
      ),
      const HitRuleSample(
        key: '1.1.1.1|src',
        target: '1.1.1.1',
        rule: '源',
        packets: 2,
      ),
    ]);
    expect(mid.hits, hasLength(1));
    expect(mid.hits.single.rule, '目的');
    expect(mid.alerts, isEmpty); // 同目标仍在 30s 内

    now = now.add(const Duration(seconds: 25));
    final again = m.observeSamples([
      const HitRuleSample(
        key: '1.1.1.1|src',
        target: '1.1.1.1',
        rule: '源',
        packets: 8,
      ),
      const HitRuleSample(
        key: '1.1.1.1|dst',
        target: '1.1.1.1',
        rule: '目的',
        packets: 5,
      ),
    ]);
    expect(again.hits, hasLength(1));
    expect(again.alerts, hasLength(1));
    expect(again.alerts.first.delta, 6);
  });

  test('计数清零或下降不告警，只更新基线', () {
    final m = HitMonitor();
    m.observe({'1.1.1.1|src': 20}, targets: {'1.1.1.1|src': '1.1.1.1'});
    expect(
      m.observe({'1.1.1.1|src': 0}, targets: {'1.1.1.1|src': '1.1.1.1'}).hits,
      isEmpty,
    );
    expect(
      m.observe({'1.1.1.1|src': 2}, targets: {'1.1.1.1|src': '1.1.1.1'}).hits,
      hasLength(1),
    );
  });

  test('reset 后需重新建基线', () {
    final m = HitMonitor();
    m.observe({'1.1.1.1|src': 1}, targets: {'1.1.1.1|src': '1.1.1.1'});
    expect(
      m.observe({'1.1.1.1|src': 2}, targets: {'1.1.1.1|src': '1.1.1.1'}).hits,
      hasLength(1),
    );
    m.reset();
    expect(m.primed, isFalse);
    expect(
      m.observe({'1.1.1.1|src': 99}, targets: {'1.1.1.1|src': '1.1.1.1'}).hits,
      isEmpty,
    );
  });
}
