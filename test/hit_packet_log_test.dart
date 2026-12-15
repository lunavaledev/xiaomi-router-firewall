import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/hit_packet_log.dart';

void main() {
  test('iptablesInsertDropWithLog 先 DROP 再 LOG 插链首', () {
    final cmds = iptablesInsertDropWithLog(
      chain: 'FORWARD',
      match: '-s 1.2.3.4',
    );
    expect(cmds, hasLength(2));
    expect(cmds[0], 'iptables -I FORWARD 1 -s 1.2.3.4 -j DROP');
    expect(cmds[1], contains('-j LOG'));
    expect(cmds[1], contains(kHitLogPrefix));
    expect(cmds[1], isNot(contains('-m limit')));
  });

  test('parseHitPacketLine 提取 SRC/DST', () {
    const line =
        'kern.warn kernel: [123] $kHitLogPrefix IN=br-lan OUT=eth1 '
        'SRC=192.168.31.20 DST=8.8.8.8 LEN=60 PROTO=UDP SPT=5353 DPT=53';
    final ev = parseHitPacketLine(line);
    expect(ev, isNotNull);
    expect(ev!.srcIp, '192.168.31.20');
    expect(ev.dstIp, '8.8.8.8');
    expect(ev.inIface, 'br-lan');
    expect(ev.outIface, 'eth1');
    expect(ev.proto, 'UDP');
    expect(ev.spt, '5353');
    expect(ev.dpt, '53');
  });

  test('parseHitPacketLog 去重同指纹', () {
    const a =
        'XRF: IN=br-lan OUT=eth1 SRC=10.0.0.2 DST=1.1.1.1 PROTO=TCP SPT=1 DPT=443';
    const b =
        'XRF: IN=br-lan OUT=eth1 SRC=10.0.0.2 DST=1.1.1.1 PROTO=TCP SPT=1 DPT=443';
    const c =
        'XRF: IN=br-lan OUT=eth1 SRC=10.0.0.3 DST=1.1.1.1 PROTO=TCP SPT=2 DPT=443';
    final list = parseHitPacketLog('$a\n$b\n$c');
    expect(list, hasLength(2));
    expect(list.map((e) => e.srcIp).toList(), ['10.0.0.2', '10.0.0.3']);
  });

  test('HitPacketLogDeduper 仍在缓冲区不重复上报', () {
    var now = DateTime(2026, 1, 1, 12, 0, 0);
    final d = HitPacketLogDeduper(window: const Duration(seconds: 3));
    const ev = HitPacketEvent(srcIp: '1.1.1.1', dstIp: '2.2.2.2');
    expect(d.takeNew([ev], now: now), hasLength(1));
    now = now.add(const Duration(seconds: 1));
    expect(d.takeNew([ev], now: now), isEmpty);
    // 时间过了但同一行仍在 tail 结果里 → 仍不去重放行
    now = now.add(const Duration(seconds: 30));
    expect(d.takeNew([ev], now: now), isEmpty);
    // 滚出缓冲区后可再次视为新事件
    expect(d.takeNew(const <HitPacketEvent>[], now: now), isEmpty);
    now = now.add(const Duration(seconds: 1));
    expect(d.takeNew([ev], now: now), hasLength(1));
  });

  test('hitChannelFromDpt 映射域名通道', () {
    expect(hitChannelFromDpt('53'), 'DNS');
    expect(hitChannelFromDpt('80'), 'HTTP');
    expect(hitChannelFromDpt('443'), 'HTTPS');
    expect(hitChannelFromDpt('22'), isNull);
  });
}
