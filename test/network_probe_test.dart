import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/core/network_probe.dart';

void main() {
  group('虚拟网卡判定', () {
    test('识别常见 TUN/VPN 接口', () {
      expect(NetworkProbe.isVirtualIface('utun1024'), isTrue);
      expect(NetworkProbe.isVirtualIface('utun0'), isTrue);
      expect(NetworkProbe.isVirtualIface('tun0'), isTrue);
      expect(NetworkProbe.isVirtualIface('wg0'), isTrue);
      expect(NetworkProbe.isVirtualIface('Clash Meta'), isTrue);
      expect(NetworkProbe.isVirtualIface('WireGuard Tunnel'), isTrue);
      expect(NetworkProbe.isVirtualIface('vEthernet (Default Switch)'), isTrue);
    });

    test('物理网卡不被误判为虚拟', () {
      expect(NetworkProbe.isVirtualIface('en0'), isFalse);
      expect(NetworkProbe.isVirtualIface('eth0'), isFalse);
      expect(NetworkProbe.isVirtualIface('wlan0'), isFalse);
      expect(NetworkProbe.isPhysicalIface('en0'), isTrue);
      expect(NetworkProbe.isPhysicalIface('eth0'), isTrue);
      expect(NetworkProbe.isPhysicalIface('utun1024'), isFalse);
    });

    test('名字兜底识别 VMware / Mihomo', () {
      expect(NetworkProbe.isVirtualIface('Mihomo'), isTrue);
      expect(NetworkProbe.isVirtualIface('VMware Network Adapter VMnet1'), isTrue);
      expect(NetworkProbe.isVirtualIface('VMware Network Adapter VMnet8'), isTrue);
    });
  });

  group('局域网网关过滤', () {
    test('排除 Fake-IP / 环回 / 链路本地', () {
      expect(NetworkProbe.isLanGateway('198.18.0.1'), isFalse);
      expect(NetworkProbe.isLanGateway('198.19.1.1'), isFalse);
      expect(NetworkProbe.isLanGateway('127.0.0.1'), isFalse);
      expect(NetworkProbe.isLanGateway('169.254.1.1'), isFalse);
      expect(NetworkProbe.isLanGateway('224.0.0.1'), isFalse);
    });

    test('接受常见私网网关', () {
      expect(NetworkProbe.isLanGateway('192.168.31.1'), isTrue);
      expect(NetworkProbe.isLanGateway('192.168.1.1'), isTrue);
      expect(NetworkProbe.isLanGateway('10.0.0.1'), isTrue);
      expect(NetworkProbe.isLanGateway('172.16.0.1'), isTrue);
    });
  });

  group('候选排序', () {
    test('优先物理网卡局域网网关，忽略 TUN Fake-IP', () {
      final best = NetworkProbe.pickBestGateway([
        GatewayHit('198.18.0.1', iface: 'utun1024', source: 'vpn'),
        GatewayHit('192.168.31.1', iface: 'en0', source: 'lan'),
      ]);
      expect(best?.ip, '192.168.31.1');
      expect(best?.iface, 'en0');
    });

    test('仅有 TUN 候选时返回 null', () {
      final best = NetworkProbe.pickBestGateway([
        GatewayHit('198.18.0.1', iface: 'utun1024', source: 'vpn'),
        GatewayHit('10.0.0.1', iface: 'tun0', source: 'vpn2'),
      ]);
      expect(best, isNull);
    });

    test('多个物理候选时偏好 192.168.*.1', () {
      final best = NetworkProbe.pickBestGateway([
        GatewayHit('10.8.0.1', iface: 'en1', source: 'a'),
        GatewayHit('192.168.31.1', iface: 'en0', source: 'b'),
      ]);
      expect(best?.ip, '192.168.31.1');
    });
  });
}
