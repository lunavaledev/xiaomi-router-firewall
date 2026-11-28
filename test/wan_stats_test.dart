import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/firewall_service.dart';
import 'package:xiaomi_router_firewall/ui/widgets/common.dart';

void main() {
  group('parseWanStats', () {
    test('从默认路由 + /proc/net/dev 解析 eth1', () {
      const raw = '''
1.1.1.1 via 192.168.1.1 dev eth1  src 192.168.1.8
    cache
---NETDEV---
Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
  eth1: 25341233793 54665858   16 97871    0     0          0         0 18432675249 56121171    0    0    0     0       0          0
br-lan: 7893736355 40567302    0    5    0     0          0         0 15374070634 37471875    0    0    0     0       0          0
''';
      final wan = FirewallService.parseWanStats(raw);
      expect(wan, isNotNull);
      expect(wan!.iface, 'eth1');
      expect(wan.ip, '192.168.1.8');
      expect(wan.rxBytes, 25341233793);
      expect(wan.txBytes, 18432675249);
    });

    test('无默认路由时回退候选口', () {
      const raw = '''
---NETDEV---
  eth1: 100 1 0 0 0 0 0 0 200 2 0 0 0 0 0 0
''';
      final wan = FirewallService.parseWanStats(raw);
      expect(wan?.iface, 'eth1');
      expect(wan?.rxBytes, 100);
      expect(wan?.txBytes, 200);
    });
  });

  group('formatRateBps', () {
    test('分级显示', () {
      expect(formatRateBps(0), '0 B/s');
      expect(formatRateBps(512), '512 B/s');
      expect(formatRateBps(1500), '1.5 KB/s');
      expect(formatRateBps(2.5 * 1000 * 1000), '2.50 MB/s');
    });
  });
}
