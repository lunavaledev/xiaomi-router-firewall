import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/wan_public_ip_history.dart';

void main() {
  group('WanPublicIpHistory', () {
    test('仅在 IP 变化时追加，并保留 previous', () {
      final h = WanPublicIpHistory();
      final at = DateTime(2026, 12, 12, 12, 0, 0);
      expect(h.record(at, '1.2.3.4'), isTrue);
      expect(h.record(at.add(const Duration(minutes: 1)), '1.2.3.4'), isFalse);
      expect(h.record(at.add(const Duration(minutes: 2)), '5.6.7.8'), isTrue);

      expect(h.events, hasLength(2));
      expect(h.currentIp, '5.6.7.8');
      expect(h.events.first.previousIp, '');
      expect(h.events.last.previousIp, '1.2.3.4');
    });

    test('拒绝私网 / 非法地址', () {
      final h = WanPublicIpHistory();
      final at = DateTime(2026, 12, 12, 12, 0, 0);
      expect(h.record(at, '192.168.1.1'), isFalse);
      expect(h.record(at, '10.0.0.1'), isFalse);
      expect(h.record(at, '100.64.1.2'), isFalse);
      expect(h.record(at, 'not-an-ip'), isFalse);
      expect(h.events, isEmpty);
    });

    test('parseProbeOutput 提取首个公网 IPv4', () {
      expect(
        WanPublicIpHistory.parseProbeOutput('1.2.3.4\n'),
        '1.2.3.4',
      );
      expect(
        WanPublicIpHistory.parseProbeOutput('current ip: 8.8.4.4 ok'),
        '8.8.4.4',
      );
      expect(
        WanPublicIpHistory.parseProbeOutput('192.168.1.1\n'),
        isNull,
      );
    });

    test('publicLookingIp 仅接受公网形态', () {
      expect(WanPublicIpHistory.publicLookingIp('8.8.8.8'), '8.8.8.8');
      expect(WanPublicIpHistory.publicLookingIp('192.168.31.1'), isNull);
    });

    test('recentChanges 新→旧', () {
      final h = WanPublicIpHistory();
      final at = DateTime(2026, 12, 12, 12, 0, 0);
      h.record(at, '1.1.1.1');
      h.record(at.add(const Duration(hours: 1)), '2.2.2.2');
      h.record(at.add(const Duration(hours: 2)), '3.3.3.3');
      final recent = h.recentChanges(now: at.add(const Duration(hours: 3)));
      expect(recent.map((e) => e.ip).toList(), ['3.3.3.3', '2.2.2.2', '1.1.1.1']);
    });
  });
}
