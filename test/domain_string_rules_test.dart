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
      expect(
        DomainStringRules.dnsHexString('example.com', withRootNull: true),
        '|076578616d706c6503636f6d00|',
      );
    });

    test('buildBlockCommands covers selected channels', () {
      final cmds = DomainStringRules.buildBlockCommands(
        DomainBlock(domain: 'example.com', blockDns: true, blockHttp: true, blockHttps: false),
      );
      // 先 purge 再 insert：每条 DROP 配 LOG（FORWARD/INPUT DNS → 4；HTTP 两针 → 各 2）
      expect(cmds.where((c) => c.contains('-I ') && c.contains('--dport 53') && c.contains('hex-string')).length, 4);
      expect(cmds.where((c) => c.contains('-I ') && c.contains('--dport 80') && c.contains('Host: example.com')).length, 2);
      expect(cmds.where((c) => c.contains('-I ') && c.contains('--dport 80') && c.contains('".example.com"')).length, 2);
      expect(cmds.where((c) => c.contains('-I ') && c.contains('-j LOG')).isNotEmpty, isTrue);
      expect(cmds.any((c) => c.contains('-I ') && c.contains('--dport 443')), isFalse);
      expect(cmds.any((c) => c.contains('-D ') && c.contains('--dport 443')), isTrue);
    });

    test('exact match mode uses length-prefixed / QNAME-window rules', () {
      final cmds = DomainStringRules.buildBlockCommands(
        DomainBlock(
          domain: 'example.com',
          matchMode: DomainMatchMode.exact,
          blockDns: true,
          blockHttp: true,
          blockHttps: true,
        ),
      );
      final inserts = cmds.where((c) => c.contains('-I ')).toList();
      expect(inserts.any((c) => c.contains('076578616d706c6503636f6d00') && c.contains('--dport 53')), isTrue);
      expect(inserts.any((c) => c.contains('--dport 80') && c.contains(DomainStringRules.httpExactHostHex('example.com'))), isTrue);
      expect(inserts.any((c) => c.contains('--dport 443') && c.contains('|000b6578616d706c652e636f6d|')), isTrue);
      expect(inserts.any((c) => c.contains('".example.com"')), isFalse);
      expect(inserts.any((c) => c.contains('--string "example.com"')), isFalse);
    });

    test('httpMatchStrings covers apex and subdomain host', () {
      expect(DomainStringRules.httpMatchStrings('baidu.com'), ['Host: baidu.com', '.baidu.com']);
      expect(DomainStringRules.textHasCompleteHttpRules(
        'Host: baidu.com\n.baidu.com',
        'baidu.com',
      ), isTrue);
      expect(DomainStringRules.textHasCompleteHttpRules('Host: baidu.com', 'baidu.com'), isFalse);
      expect(
        DomainStringRules.textHasCompleteHttpRules(
          DomainStringRules.httpExactHostHex('baidu.com'),
          'baidu.com',
          mode: DomainMatchMode.exact,
        ),
        isTrue,
      );
    });

    test('persistence block embeds domain-string rules', () {
      final block = FirewallService.renderPersistenceBlockStatic(
        const [],
        domains: [DomainBlock(domain: 'ads.example.com')],
      );
      expect(block.contains('domain-string'), isTrue);
      expect(block.contains('ads.example.com loose'), isTrue);
      expect(block.contains('--dport 53'), isTrue);
      expect(block.contains('--dport 443'), isTrue);

      final exact = FirewallService.renderPersistenceBlockStatic(
        const [],
        domains: [DomainBlock(domain: 'ads.example.com', matchMode: DomainMatchMode.exact)],
      );
      expect(exact.contains('ads.example.com exact'), isTrue);
      expect(exact.contains('|000f'), isTrue); // SNI length prefix for ads.example.com (15)
    });

    test('removeLegacyDomainLines strips matching rows', () {
      const body = '''
# keep
iptables -I FORWARD 1 -s 1.2.3.4 -j DROP
# --- domain ads.example.com loose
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

    test('hitRuleCounters splits channels and only rising kinds matter for summary', () {
      final hex = DomainStringRules.dnsHexString('ads.example.com');
      final bare = hex.substring(1, hex.length - 1);
      final snap = Snapshot(
        host: 'r',
        transport: Transport.ssh,
        takenAt: DateTime(2026, 1, 1),
        kernel: '',
        model: '',
        rules: [
          LiveRule(
            chain: 'FORWARD',
            lineNumber: 1,
            target: 'DROP',
            source: '0.0.0.0/0',
            destination: '0.0.0.0/0',
            packets: 3,
            bytes: 0,
            raw:
                'udp dpt:53 STRING match $bare',
          ),
          LiveRule(
            chain: 'FORWARD',
            lineNumber: 2,
            target: 'DROP',
            source: '0.0.0.0/0',
            destination: '0.0.0.0/0',
            packets: 9,
            bytes: 0,
            raw: 'tcp dpt:443 STRING match "ads.example.com"',
          ),
        ],
        firewallUser: '',
        arpTable: '',
        interfaces: '',
      );
      final t = DomainBlock(
        domain: 'ads.example.com',
        blockDns: true,
        blockHttp: true,
        blockHttps: true,
      );
      final counters = DomainStringRules.hitRuleCounters(snap, t);
      expect(counters.map((e) => e.rule).toList(), ['DNS', 'HTTPS']);
      expect(counters.firstWhere((e) => e.rule == 'DNS').packets, 3);
      expect(counters.firstWhere((e) => e.rule == 'HTTPS').packets, 9);
      expect(DomainStringRules.hitRuleSummary(snap, t), 'DNS · HTTPS');
    });
  });
}
