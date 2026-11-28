import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/models/models.dart';
import 'package:xiaomi_router_firewall/services/firewall_service.dart';

void main() {
  test('countOnlineDevices 忽略 FAILED/INCOMPLETE', () {
    const arp = '''
192.168.31.2 dev br-lan lladdr aa:bb:cc:dd:ee:01 REACHABLE
192.168.31.3 dev br-lan lladdr aa:bb:cc:dd:ee:02 STALE
192.168.31.4 dev br-lan  FAILED
192.168.31.5 dev br-lan  INCOMPLETE
192.168.31.2 dev br-lan lladdr aa:bb:cc:dd:ee:01 DELAY
''';
    expect(FirewallService.countOnlineDevices(arp), 2);
  });

  test('countOnlineDevices 不计 WAN 侧在线邻居', () {
    const arp = '''
192.168.31.2 dev br-lan lladdr aa:bb:cc:dd:ee:01 REACHABLE
192.168.1.1 dev eth1 lladdr 11:22:33:44:55:66 REACHABLE
''';
    expect(FirewallService.countOnlineDevices(arp), 1);
  });

  test('parseArpNeighbors 按网口与状态分类', () {
    const arp = '''
IP address       HW type     Flags       HW address            Mask     Device
192.168.31.2     0x1         0x2         aa:bb:cc:dd:ee:01     *        br-lan
192.168.31.9     0x1         0x0         00:00:00:00:00:00     *        br-lan
192.168.1.165    0x1         0x0         00:00:00:00:00:00     *        eth1
10.0.0.8         0x1         0x2         de:ad:be:ef:00:01     *        eth1
192.168.50.3     0x1         0x2         01:02:03:04:05:06     *        dummy0
192.168.31.8 dev br-lan lladdr aa:bb:cc:dd:ee:08 STALE
192.168.31.7 dev br-lan  FAILED
''';
    final list = FirewallService.parseArpNeighbors(arp);
    expect(list.length, 7);

    ArpNeighbor one(String ip) => list.firstWhere((e) => e.ip == ip);

    expect(one('192.168.31.2').zone, ArpZone.lan);
    expect(one('192.168.31.8').zone, ArpZone.lan);
    expect(one('192.168.31.8').state, 'STALE');

    expect(one('10.0.0.8').zone, ArpZone.wan);
    expect(one('10.0.0.8').iface, 'eth1');

    expect(one('192.168.31.9').zone, ArpZone.failed);
    expect(one('192.168.1.165').zone, ArpZone.failed);
    expect(one('192.168.31.7').zone, ArpZone.failed);

    expect(one('192.168.50.3').zone, ArpZone.other);
  });
}
