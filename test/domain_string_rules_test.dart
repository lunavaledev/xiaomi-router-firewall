import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/models/models.dart';
import 'package:xiaomi_router_firewall/services/domain_string_rules.dart';
import 'package:xiaomi_router_firewall/services/firewall_service.dart';

void main() {
  group('DomainStringRules', () {
    test('normalize strips protocol/path/port/trailing-dot', () {
      expect(DomainStringRules.normalize('HTTPS://Example.COM/path?x=1'), 'example.com');
      expect(DomainStringRules.normalize('cdn.example.org:443'), 'cdn.example.org');
      expect(DomainStringRules.normalize('a.b.c.'), 'a.b.c');
    });

    test('isValidDomain rejects IP and bare labels', () {
      expect(DomainStringRules.isValidDomain('example.com'), isTrue);
      expect(DomainStringRules.isValidDomain('192.168.1.1'), isFalse);
      expect(DomainStringRules.isValidDomain('localhost'), isFalse);
      expect(DomainStringRules.isValidDomain('-bad.com'), isFalse);
    });

    test('dnsHexString encodes DNS labels', () {
      // example.com → 07 example 03 com
      expect(
        DomainStringRules.dnsHexString('example.com'),
        '|076578616d706c6503636f6d|',
      );
    });

    test('buildBlockCommands covers selected channels', () {
      final cmds = DomainStringRules.buildBlockCommands(
        DomainBlock(domain: 'example.com', blockDns: true, blockHttp: true, blockHttps: false),
      );
      // 先 purge 再 insert：解封命令会清掉全部通道，插入仅覆盖勾选通道
      expect(cmds.where((c) => c.contains('-I ') && c.contains('--dport 53') && c.contains('hex-string')).length, 2);
      // HTTP：apex Host + 子域 .domain 各一条
      expect(cmds.where((c) => c.contains('-I ') && c.contains('--dport 80') && c.contains('Host: example.com')).length, 1);
      expect(cmds.where((c) => c.contains('-I ') && c.contains('--dport 80') && c.contains('".example.com"')).length, 1);
      expect(cmds.any((c) => c.contains('-I ') && c.contains('--dport 443')), isFalse);
      expect(cmds.any((c) => c.contains('-D ') && c.contains('--dport 443')), isTrue);
    });

    test('httpMatchStrings covers apex and subdomain host', () {
      expect(DomainStringRules.httpMatchStrings('baidu.com'), ['Host: baidu.com', '.baidu.com']);
      expect(DomainStringRules.textHasCompleteHttpRules(
        'Host: baidu.com\n.baidu.com',
        'baidu.com',
      ), isTrue);
      expect(DomainStringRules.textHasCompleteHttpRules('Host: baidu.com', 'baidu.com'), isFalse);
    });

    test('persistence block embeds domain-string rules', () {
      final block = FirewallService.renderPersistenceBlockStatic(
        const [],
        domains: [DomainBlock(domain: 'ads.example.com')],
      );
      expect(block.contains('domain-string'), isTrue);
      expect(block.contains('ads.example.com'), isTrue);
      expect(block.contains('--dport 53'), isTrue);
      expect(block.contains('--dport 443'), isTrue);
    });

    test('removeLegacyDomainLines strips matching rows', () {
      const body = '''
# keep
iptables -I FORWARD 1 -s 1.2.3.4 -j DROP
# --- domain ads.example.com
iptables -I FORWARD 1 -p udp --dport 53 -m string --hex-string "|03616473076578616d706c6503636f6d|" --algo bm --to 65535 --icase -j DROP
iptables -I FORWARD 1 -p tcp --dport 80 -m string --string "Host: ads.example.com" --algo bm --icase -j DROP
iptables -I FORWARD 1 -p tcp --dport 80 -m string --string ".ads.example.com" --algo bm --icase -j DROP
iptables -I FORWARD 1 -p tcp --dport 443 -m string --string "ads.example.com" --algo bm --to 512 -j DROP
''';
      final cleaned = FirewallService.removeLegacyDomainLines(body, ['ads.example.com']);
      expect(cleaned.contains('1.2.3.4'), isTrue);
      expect(cleaned.contains('ads.example.com'), isFalse);
      expect(cleaned.contains('--dport 53'), isFalse);
    });
  });
}
