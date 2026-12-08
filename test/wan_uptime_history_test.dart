import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/wan_uptime_history.dart';

void main() {
  group('WanUptimeHistory.record', () {
    test('同分钟多次采样全部保留', () {
      final h = WanUptimeHistory();
      final at = DateTime(2026, 12, 1, 12, 0, 10);
      h.record(at, online: true);
      h.record(at.add(const Duration(seconds: 5)), online: false);
      h.record(at.add(const Duration(seconds: 10)), online: true);

      final now = at.add(const Duration(seconds: 15));
      expect(h.samples, hasLength(3));
      expect(h.samples.map((s) => s.online).toList(), [true, false, true]);
      // series() 会按 now 做 24h 裁剪；固定日期样本必须传入接近采样的 now。
      expect(h.series(now: now), [true, false, true]);
    });

    test('summary 按采样计数且 offline 计入占比', () {
      final h = WanUptimeHistory();
      final at = DateTime(2026, 12, 1, 12, 0, 0);
      h.record(at, online: true);
      h.record(at.add(const Duration(seconds: 5)), online: false);
      h.record(at.add(const Duration(seconds: 10)), online: false);

      final s = h.summary(now: at.add(const Duration(seconds: 15)));
      expect(s.sampledCount, 3);
      expect(s.onlineSamples, 1);
      expect(s.ratio, closeTo(1 / 3, 0.01));
    });

    test('超过 24h 的采样会被裁剪', () {
      final h = WanUptimeHistory();
      final now = DateTime(2026, 12, 1, 12, 0, 0);
      h.record(now.subtract(const Duration(hours: 25)), online: true);
      h.record(now.subtract(const Duration(hours: 1)), online: false);
      h.record(now, online: true);

      expect(h.samples, hasLength(2));
      expect(h.samples.map((s) => s.online).toList(), [false, true]);
    });

    test('record 标记 dirty，不立刻要求落盘成功语义', () {
      final h = WanUptimeHistory();
      expect(h.isDirty, isFalse);
      h.record(DateTime(2026, 12, 1, 12, 0, 0), online: true);
      expect(h.isDirty, isTrue);
    });

    test('outages 合并连续无网采样', () {
      final h = WanUptimeHistory();
      final at = DateTime(2026, 12, 1, 12, 0, 0);
      h.record(at, online: true);
      h.record(at.add(const Duration(seconds: 5)), online: false);
      h.record(at.add(const Duration(seconds: 10)), online: false);
      h.record(at.add(const Duration(seconds: 15)), online: true);
      h.record(at.add(const Duration(seconds: 20)), online: false);

      final o = h.outages(now: at.add(const Duration(seconds: 25)));
      expect(o, hasLength(2));
      expect(o[0].samples, 2);
      expect(o[1].samples, 1);
    });
  });
}
