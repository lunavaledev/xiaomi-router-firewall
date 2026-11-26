import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/core/remote_session.dart';
import 'package:xiaomi_router_firewall/services/firewall_service.dart';

void main() {
  group('stripTelnetEcho', () {
    test('剥掉长命令折行回显，保留真实输出', () {
      const command =
          'cat /proc/sys/kernel/hostname 2>/dev/null; cat /tmp/sysinfo/model 2>/dev/null; '
          'cat /proc/device-tree/model 2>/dev/null; uci -q get misc.hardware.model 2>/dev/null';
      const raw = '''
cat /proc/sys/kernel/hostname 2>/dev/null; cat /tmp/sysinfo/mo
del 2>/dev/null; cat /proc/device-tree/model 2>/dev/null; uci -q get misc.hardwa
re.model 2>/dev/null; echo __WB_1__:0
XiaoQiang
RD03
Xiaomi Router AX3000T
''';
      final out = stripTelnetEcho(raw, command, '__WB_1__');
      expect(out.contains('XiaoQiang'), isTrue);
      expect(out.contains('RD03'), isTrue);
      expect(out.contains('Xiaomi Router AX3000T'), isTrue);
      expect(out.contains('2>/dev/null'), isFalse);
      expect(out.contains('cat /tmp'), isFalse);
      expect(out.contains('re.model'), isFalse);
    });
  });

  group('formatModel', () {
    test('过滤回显碎片并去重连接', () {
      const raw = '''
cat /proc/sys/kernel/hostname 2>/dev/null; cat /tmp/sysinfo/mo
del 2>/dev/null;
XiaoQiang
RD03
re.model
echo
''';
      final model = FirewallService.formatModel(raw);
      expect(model, 'XiaoQiang · RD03');
    });

    test('保留正常型号名', () {
      expect(
        FirewallService.formatModel('XiaoQiang\nXiaomi Router AX3000T\n'),
        'XiaoQiang · Xiaomi Router AX3000T',
      );
    });
  });
}
