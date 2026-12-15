import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/models/models.dart';
import 'package:xiaomi_router_firewall/services/block_list_rules.dart';

void main() {
  group('BlockListRules', () {
    test('encode includes IP and domain lines', () {
      final text = BlockListRules.encode(
        [BlockTarget(ip: '192.168.31.10', note: 'cam')],
        domains: [
          DomainBlock(domain: 'ads.example.com', note: '广告', blockHttps: false),
        ],
      );
      expect(text.contains('192.168.31.10 cam'), isTrue);
      expect(
        text.split('\n').any((l) => l.trim() == 'domain ads.example.com dns http 广告'),
        isTrue,
      );
      expect(
        text.split('\n').any((l) => l.trim().startsWith('domain ads.example.com') && l.contains('https')),
        isFalse,
      );
    });

    test('decode accepts IP, domain prefix, and bare domain', () {
      const text = '''
# comment
192.168.31.10 living
10.0.0.1,office
domain ads.example.com dns http 广告
baidu.com
example.org https only-sni
''';
      final parsed = BlockListRules.decode(text);
      expect(parsed.targets.map((t) => t.ip), ['192.168.31.10', '10.0.0.1']);
      expect(parsed.targets.first.note, 'living');
      expect(parsed.targets.last.note, 'office');

      expect(parsed.domains.length, 3);
      final ads = parsed.domains.firstWhere((d) => d.domain == 'ads.example.com');
      expect(ads.blockDns, isTrue);
      expect(ads.blockHttp, isTrue);
      expect(ads.blockHttps, isFalse);
      expect(ads.note, '广告');

      final baidu = parsed.domains.firstWhere((d) => d.domain == 'baidu.com');
      expect(baidu.blockDns && baidu.blockHttp && baidu.blockHttps, isTrue);

      final org = parsed.domains.firstWhere((d) => d.domain == 'example.org');
      expect(org.blockDns, isFalse);
      expect(org.blockHttp, isFalse);
      expect(org.blockHttps, isTrue);
      expect(org.note, 'only-sni');
      expect(parsed.invalidCount, 0);
    });

    test('decode dedups and counts invalids', () {
      const text = '''
192.168.1.1
192.168.1.1
not-a-target
domain baidu.com
baidu.com
''';
      final parsed = BlockListRules.decode(text);
      expect(parsed.targets.length, 1);
      expect(parsed.domains.length, 1);
      expect(parsed.duplicateCount, 2);
      expect(parsed.invalidCount, 1);
    });

    test('round-trip preserves enabled channels', () {
      final originalDomains = [
        DomainBlock(domain: 'a.example.com', blockDns: true, blockHttp: false, blockHttps: true, note: 'x'),
      ];
      final text = BlockListRules.encode(
        [BlockTarget(ip: '1.2.3.4')],
        domains: originalDomains,
      );
      final parsed = BlockListRules.decode(text);
      expect(parsed.targets.single.ip, '1.2.3.4');
      final d = parsed.domains.single;
      expect(d.domain, 'a.example.com');
      expect(d.blockDns, isTrue);
      expect(d.blockHttp, isFalse);
      expect(d.blockHttps, isTrue);
      expect(d.note, 'x');
      expect(d.matchMode, DomainMatchMode.loose);
    });

    test('encode/decode preserves exact match mode', () {
      final text = BlockListRules.encode(
        const [],
        domains: [
          DomainBlock(
            domain: 'gjfzpt.cn',
            matchMode: DomainMatchMode.exact,
            note: '反诈',
          ),
        ],
      );
      expect(
        text.split('\n').any((l) => l.trim() == 'domain gjfzpt.cn dns http https exact 反诈'),
        isTrue,
      );
      final parsed = BlockListRules.decode(text);
      expect(parsed.domains.single.matchMode, DomainMatchMode.exact);
      expect(parsed.domains.single.note, '反诈');
    });
  });
}
