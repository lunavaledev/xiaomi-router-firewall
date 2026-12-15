import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/core/remote_session.dart';
import 'package:xiaomi_router_firewall/models/models.dart';
import 'package:xiaomi_router_firewall/services/firewall_service.dart';
import 'package:xiaomi_router_firewall/services/iptables_rule_edit.dart';

class _FakeSession extends RemoteSession {
  _FakeSession(this.outputs);

  final Map<String, String> outputs;
  final List<String> executed = [];

  @override
  Future<void> connect() async {}

  @override
  Future<void> close() async {}

  @override
  bool get isConnected => true;

  @override
  String get fingerprint => 'fake';

  @override
  Future<CommandResult> runUnlocked(
    String command, {
    Duration timeout = const Duration(seconds: 30),
    bool silent = false,
  }) async {
    executed.add(command);
    for (final k in outputs.keys) {
      if (command.contains(k)) {
        return CommandResult(command: command, stdout: outputs[k]!, stderr: '', exitCode: 0);
      }
    }
    return CommandResult(command: command, stdout: '', stderr: '', exitCode: 0);
  }
}

void main() {
  main2();
  group('iptables 输出解析', () {
    test('解析 FORWARD 链的双向 DROP 与计数', () {
      const text = '''
Chain INPUT (policy ACCEPT 120 packets, 9876 bytes)
num   pkts bytes target     prot opt in     out     source               destination
1        0     0 DROP       all  --  *      *       192.168.31.165        0.0.0.0/0

Chain FORWARD (policy ACCEPT 1 packets, 60 bytes)
num   pkts bytes target     prot opt in     out     source               destination
1        0     0 DROP       all  --  *      *       0.0.0.0/0            192.168.31.165
2        0     0 DROP       all  --  *      *       192.168.31.165        0.0.0.0/0
3      172 13000 DROP       all  --  *      *       0.0.0.0/0            165.154.6.81
''';
      final rules = FirewallService.parseRules(text);
      expect(rules.length, 4);
      expect(rules.where((r) => r.chain == 'FORWARD').length, 3);
      expect(rules.firstWhere((r) => r.destination == '165.154.6.81').packets, 172);
      expect(rules.firstWhere((r) => r.source == '192.168.31.165').target, 'DROP');
    });

    test('空链（如 macfilter_wan）也会进入 chains 列表', () {
      const text = '''
Chain FORWARD (policy ACCEPT 0 packets, 0 bytes)
num   pkts bytes target     prot opt in     out     source               destination
1        0     0 macfilter_wan all  --  *      *       0.0.0.0/0            0.0.0.0/0

Chain macfilter_wan (1 references)
num   pkts bytes target     prot opt in     out     source               destination
''';
      final parsed = FirewallService.parseIptables(text);
      expect(parsed.rules.length, 1);
      expect(parsed.rules.single.target, 'macfilter_wan');
      expect(parsed.chains, containsAll(['FORWARD', 'macfilter_wan']));
      expect(parsed.rules.where((r) => r.chain == 'macfilter_wan'), isEmpty);
    });
  });

  group('iptables -S 规则编辑', () {
    test('解析并重建保留匹配扩展', () {
      const line =
          '-A FORWARD -s 192.168.31.165/32 -p tcp -m tcp --dport 443 -j DROP';
      final spec = IptablesRuleSpec.parse(line, chain: 'FORWARD');
      expect(spec.source, '192.168.31.165/32');
      expect(spec.protocol, 'tcp');
      expect(spec.target, 'DROP');
      expect(spec.rest, contains('-m tcp'));
      expect(spec.rest, contains('--dport 443'));
      final args = spec.toArgs();
      expect(args, contains('-s 192.168.31.165/32'));
      expect(args, contains('-j DROP'));
      expect(args, contains('--dport 443'));
      expect(IptablesRuleSpec.validateArgs(args), isNull);
    });

    test('拒绝缺少 -j 或不安全字符', () {
      expect(IptablesRuleSpec.validateArgs('-s 1.2.3.4'), isNotNull);
      expect(IptablesRuleSpec.validateArgs('-s 1.2.3.4 -j DROP; reboot'), isNotNull);
    });
  });

  group('持久化块合并', () {
    test('重复应用只保留一个受管块且不丢失原有内容', () {
      final session = _FakeSession({});
      final svc = FirewallService(session);
      final block = FirewallService.renderPersistenceBlockStatic([
        BlockTarget(ip: '192.168.31.165', note: 'LAN 疑似目标设备'),
      ]);
      final once = svc.mergeFirewallUser('# 原始内容\necho hello\n', block);
      final twice = svc.mergeFirewallUser(once, block);
      expect(RegExp(r'managed block').allMatches(twice).length, 2);
      final ruleLines = twice
          .split('\n')
          .where((l) => l.trim().startsWith('iptables'))
          .where((l) => l.contains('192.168.31.165'))
          .length;
      // 双向 FORWARD ×（DROP + LOG）= 4
      expect(ruleLines, 4, reason: '双向 FORWARD 各含 DROP+LOG，不含重复');
      expect(twice.contains('echo hello'), isTrue);
      expect(twice.contains('-j LOG'), isTrue);
    });

    test('默认只生成双向 FORWARD，不生成 INPUT', () {
      final block = FirewallService.renderPersistenceBlockStatic([
        BlockTarget(ip: '165.154.6.81'),
      ]);
      // 每方向 DROP+LOG 各 2 条
      expect(RegExp(r'iptables -I FORWARD 1 -s 165\.154\.6\.81').allMatches(block).length, 2);
      expect(RegExp(r'iptables -I FORWARD 1 -d 165\.154\.6\.81').allMatches(block).length, 2);
      expect(block.contains('iptables -I INPUT'), isFalse);
      expect(block.contains('-j LOG'), isTrue);
    });

    test('显式开启 blockInput 才生成 INPUT 规则', () {
      final block = FirewallService.renderPersistenceBlockStatic([
        BlockTarget(ip: '192.168.1.165', blockInput: true),
      ]);
      expect(block.contains('iptables -I INPUT 1 -s 192.168.1.165'), isTrue);
      expect(block.contains('iptables -I FORWARD 1 -s 192.168.1.165'), isTrue);
      expect(block.contains('iptables -I FORWARD 1 -d 192.168.1.165'), isTrue);
      expect(block.contains('-j LOG'), isTrue);
    });
  });

  group('核查判定', () {
    test('识别缺失 INPUT 与未持久化', () {
      final snap = Snapshot(
        host: '192.168.31.1',
        transport: Transport.ssh,
        takenAt: DateTime(2026, 1, 1),
        kernel: '',
        model: '',
        rules: [
          LiveRule(
            chain: 'FORWARD',
            lineNumber: 1,
            target: 'DROP',
            source: '192.168.1.165',
            destination: '0.0.0.0/0',
            packets: 0,
            bytes: 0,
            raw: '',
          ),
          LiveRule(
            chain: 'FORWARD',
            lineNumber: 2,
            target: 'DROP',
            source: '0.0.0.0/0',
            destination: '192.168.1.165',
            packets: 0,
            bytes: 0,
            raw: '',
          ),
        ],
        firewallUser: 'iptables -I FORWARD 1 -s 192.168.1.165 -j DROP',
        arpTable: '',
        interfaces: '',
      );
      expect(snap.forwardBlocked('192.168.1.165'), isTrue);
      expect(snap.inputBlocked('192.168.1.165'), isFalse);
      expect(snap.persisted('192.168.1.165'), isTrue);
      expect(snap.persisted('165.154.6.81'), isFalse);
      expect(snap.hitRuleSummary('192.168.1.165'), '源 · 目的');
      expect(
        snap.hitRuleCounters('192.168.1.165').map((e) => e.rule).toList(),
        ['源', '目的'],
      );
      expect(snap.forwardHitLogPresent('192.168.1.165'), isFalse);
    });

    test('forwardHitLogPresent 识别 LOG 规则', () {
      final snap = Snapshot(
        host: '192.168.31.1',
        transport: Transport.ssh,
        takenAt: DateTime(2026, 1, 1),
        kernel: '',
        model: '',
        rules: [
          LiveRule(
            chain: 'FORWARD',
            lineNumber: 1,
            target: 'LOG',
            source: '192.168.1.165',
            destination: '0.0.0.0/0',
            packets: 0,
            bytes: 0,
            raw: '',
          ),
          LiveRule(
            chain: 'FORWARD',
            lineNumber: 2,
            target: 'DROP',
            source: '192.168.1.165',
            destination: '0.0.0.0/0',
            packets: 0,
            bytes: 0,
            raw: '',
          ),
        ],
        firewallUser: '',
        arpTable: '',
        interfaces: '',
      );
      expect(snap.forwardBlocked('192.168.1.165'), isTrue);
      expect(snap.forwardHitLogPresent('192.168.1.165'), isTrue);
    });
  });
}

/// 现网 /etc/firewall.user 真实内容（小米路由器 RCM 固件）节选。
const String realFirewallUser = '''
#
#TARGET: /etc/firewall.user
#
iptables -t mangle -A FORWARD -m dscp --dscp-class BE -j MARK --set-mark 0
iptables -t mangle -A FORWARD -m dscp --dscp-class CS2 -j MARK --set-mark 2

# Block 165.154.6.81
iptables -I FORWARD 1 -s 165.154.6.81 -j DROP
iptables -I FORWARD 1 -d 165.154.6.81 -j DROP
iptables -I INPUT 1 -s 165.154.6.81 -j DROP
iptables -I FORWARD 1 -s 192.168.31.165 -j DROP
iptables -I FORWARD 1 -d 192.168.31.165 -j DROP
iptables -I FORWARD 1 -s 192.168.1.165 -j DROP
iptables -I FORWARD 1 -d 192.168.1.165 -j DROP
iptables -I INPUT 1 -s 192.168.31.165 -j DROP
''';

void main2() {
  group('现网规则识别与合并', () {
    test('识别文件中既有的三条封禁 IP', () {
      final ips = FirewallService.extractManagedIps(realFirewallUser);
      expect(ips.length, 3);
      expect(ips, contains('165.154.6.81'));
      expect(ips, contains('192.168.31.165'));
      expect(ips, contains('192.168.1.165'));
    });

    test('合并时保留 mangle DSCP 规则且不重复写入历史 IP', () {
      final svc = FirewallService(_FakeSession({}));
      final legacy = FirewallService.extractManagedIps(realFirewallUser);
      final toWrite = [
        BlockTarget(ip: '165.154.6.81'),
        BlockTarget(ip: '192.168.31.165'),
        BlockTarget(ip: '192.168.1.165'),
        BlockTarget(ip: '10.0.0.5'),
      ].where((t) => !legacy.contains(t.ip)).toList();

      final merged = svc.mergeFirewallUser(
        realFirewallUser,
        FirewallService.renderPersistenceBlockStatic(toWrite),
      );
      // 原有 mangle 规则必须保留
      expect(merged.contains('--dscp-class BE'), isTrue);
      expect(merged.contains('--dscp-class CS2'), isTrue);
      // 历史 IP 不应出现在受管块中（避免重复）
      final block = merged.split('# >>> xrf managed block').last;
      expect(block.contains('165.154.6.81'), isFalse);
      expect(block.contains('192.168.31.165'), isFalse);
      expect(block.contains('192.168.1.165'), isFalse);
      // 新目标应写入
      expect(block.contains('10.0.0.5'), isTrue);
    });

    test('全为历史规则时受管块为空但文件内容完整', () {
      final svc = FirewallService(_FakeSession({}));
      final merged = svc.mergeFirewallUser(
        realFirewallUser,
        FirewallService.renderPersistenceBlockStatic(const []),
      );
      expect(merged.contains('--dscp-class BE'), isTrue);
      expect(merged.contains('165.154.6.81'), isTrue);
      expect(merged.contains('192.168.31.165'), isTrue);
    });

    test('mergeWithDedup 生产路径不把历史 IP 写入受管块', () {
      final svc = FirewallService(_FakeSession({}));
      final merged = svc.mergeWithDedup(realFirewallUser, [
        BlockTarget(ip: '165.154.6.81'),
        BlockTarget(ip: '10.0.0.5'),
      ]);
      expect(merged.contains('--dscp-class BE'), isTrue);
      final block = merged.split('# >>> xrf managed block').last;
      expect(block.contains('165.154.6.81'), isFalse);
      expect(block.contains('10.0.0.5'), isTrue);
    });

    test('removeLegacyIpLines 可清除历史手工封禁行', () {
      final cleaned = FirewallService.removeLegacyIpLines(
        realFirewallUser,
        ['192.168.31.165', '165.154.6.81'],
      );
      expect(cleaned.contains('192.168.31.165'), isFalse);
      expect(cleaned.contains('165.154.6.81'), isFalse);
      expect(cleaned.contains('iptables -I FORWARD 1 -s 192.168.1.165'), isTrue);
      expect(cleaned.contains('--dscp-class BE'), isTrue);
    });

    test('removeLegacyIpLines 覆盖 -A、/32、ebtables 与注释', () {
      const raw = '''
# Block 10.0.0.9 old
iptables -A FORWARD -s 10.0.0.9/32 -j DROP
iptables -I INPUT -s 10.0.0.9 -j DROP
ebtables -t filter -I FORWARD -s aa:bb:cc:dd:ee:ff -j DROP
iptables -I FORWARD 1 -s 10.0.0.8 -j DROP
echo keep
''';
      final cleaned = FirewallService.removeLegacyIpLines(
        raw,
        ['10.0.0.9'],
        macs: ['aa:bb:cc:dd:ee:ff'],
      );
      expect(cleaned.contains('10.0.0.9'), isFalse);
      expect(cleaned.contains('aa:bb:cc:dd:ee:ff'), isFalse);
      expect(cleaned.contains('10.0.0.8'), isTrue);
      expect(cleaned.contains('echo keep'), isTrue);
    });
  });

  group('批量快照', () {
    test('light 快照单次命令并解析 RULES 段', () async {
      const bundled = '''
__WB_RULES__
Chain FORWARD (policy ACCEPT 1 packets, 60 bytes)
num   pkts bytes target     prot opt in     out     source               destination
1       12  1200 DROP       all  --  *      *       192.168.31.165        0.0.0.0/0
__WB_END__
''';
      final session = _FakeSession({'__WB_RULES__': bundled});
      final svc = FirewallService(session);
      final snap = await svc.snapshot(light: true, silent: true);
      expect(session.executed.length, 1);
      expect(snap.rules.length, 1);
      expect(snap.rules.first.source, '192.168.31.165');
      expect(snap.rules.first.packets, 12);
      expect(snap.kernel, isEmpty);
    });

    test('full 快照按标记切分各段', () async {
      const bundled = '''
__WB_KERNEL__
Linux miwifi 4.4.0
__WB_MODEL__
RA75
__WB_RULES__
Chain INPUT (policy ACCEPT 1 packets, 60 bytes)
num   pkts bytes target     prot opt in     out     source               destination
1        0     0 ACCEPT     all  --  *      *       0.0.0.0/0            0.0.0.0/0
__WB_FWU__
# firewall.user
__WB_ARP__
192.168.31.2 dev br-lan
__WB_IFACE__
inet 192.168.31.1/24
__WB_END__
''';
      final session = _FakeSession({'__WB_KERNEL__': bundled});
      final svc = FirewallService(session);
      final snap = await svc.snapshot();
      expect(session.executed.length, 1);
      expect(snap.kernel.contains('Linux miwifi'), isTrue);
      expect(snap.model, 'RA75');
      expect(snap.rules.length, 1);
      expect(snap.firewallUser.contains('firewall.user'), isTrue);
      expect(snap.arpTable.contains('192.168.31.2'), isTrue);
      expect(snap.interfaces.contains('192.168.31.1'), isTrue);
    });
  });

  group('规则→配置→回填', () {
    test('renderPersistenceBlock 再 parsePersistenceConfig 可还原 IP/域名', () {
      final targets = [
        BlockTarget(ip: '10.0.0.8', note: '测试 IP', mac: 'aa:bb:cc:dd:ee:01'),
        BlockTarget(ip: '1.2.3.4', note: '外网', blockInput: true),
      ];
      final domains = [
        DomainBlock(
          domain: 'example.com',
          note: '示例域',
          blockDns: true,
          blockHttp: true,
          blockHttps: false,
        ),
        DomainBlock(
          domain: 'only-sni.test',
          blockDns: false,
          blockHttp: false,
          blockHttps: true,
        ),
      ];
      final text = FirewallService.renderPersistenceBlockStatic(
        targets,
        domains: domains,
      );
      final parsed = FirewallService.parsePersistenceConfig(text);
      expect(parsed.targets.map((t) => t.ip), ['10.0.0.8', '1.2.3.4']);
      expect(parsed.targets[0].note, '测试 IP');
      expect(parsed.targets[0].mac, 'aa:bb:cc:dd:ee:01');
      expect(parsed.targets[1].blockInput, isTrue);
      expect(parsed.domains.map((d) => d.domain), ['example.com', 'only-sni.test']);
      expect(parsed.domains[0].note, '示例域');
      expect(parsed.domains[0].blockDns, isTrue);
      expect(parsed.domains[0].blockHttp, isTrue);
      expect(parsed.domains[0].blockHttps, isFalse);
      expect(parsed.domains[1].blockDns, isFalse);
      expect(parsed.domains[1].blockHttp, isFalse);
      expect(parsed.domains[1].blockHttps, isTrue);
    });

    test('无受管块时仍可从全文 iptables 行提取 IP', () {
      const raw = '''
# manual
iptables -I FORWARD 1 -s 8.8.8.8 -j DROP
iptables -I FORWARD 1 -d 8.8.8.8 -j DROP
iptables -I INPUT 1 -s 8.8.8.8 -j DROP
''';
      final parsed = FirewallService.parsePersistenceConfig(raw);
      expect(parsed.targets.single.ip, '8.8.8.8');
      expect(parsed.targets.single.blockInput, isTrue);
      expect(parsed.domains, isEmpty);
    });

    test('空受管块仍回填块外历史 IP（mergeWithDedup 场景）', () {
      final svc = FirewallService(_FakeSession({}));
      final merged = svc.mergeWithDedup(realFirewallUser, [
        BlockTarget(ip: '165.154.6.81'),
        BlockTarget(ip: '192.168.31.165'),
        BlockTarget(ip: '192.168.1.165'),
      ]);
      expect(merged.contains('# >>> xrf managed block'), isTrue);
      final block = merged.split('# >>> xrf managed block').last;
      expect(block.contains('165.154.6.81'), isFalse);

      final parsed = FirewallService.parsePersistenceConfig(merged);
      expect(
        parsed.targets.map((t) => t.ip).toSet(),
        {'165.154.6.81', '192.168.31.165', '192.168.1.165'},
      );
      expect(
        parsed.targets.firstWhere((t) => t.ip == '165.154.6.81').blockInput,
        isTrue,
      );
      expect(
        parsed.targets.firstWhere((t) => t.ip == '192.168.31.165').blockInput,
        isTrue,
      );
    });

    test('受管块内新 IP 与块外历史 IP 一并回填', () {
      final withManaged = '''
$realFirewallUser

# >>> xrf managed block
# --- 10.0.0.5 # 新目标
iptables -I FORWARD 1 -s 10.0.0.5 -j DROP
iptables -I FORWARD 1 -d 10.0.0.5 -j DROP
# <<< xrf managed block end <<<
''';
      final parsed = FirewallService.parsePersistenceConfig(withManaged);
      expect(
        parsed.targets.map((t) => t.ip).toSet(),
        {'165.154.6.81', '192.168.31.165', '192.168.1.165', '10.0.0.5'},
      );
      expect(
        parsed.targets.firstWhere((t) => t.ip == '10.0.0.5').note,
        '新目标',
      );
    });

    test('parseLiveRules 从现网 DROP 提取 IP 与域名', () {
      const text = '''
Chain FORWARD (policy DROP 0 packets, 0 bytes)
num   pkts bytes target     prot opt in     out     source               destination
1        0     0 DROP       all  --  *      *       0.0.0.0/0            0.0.0.0/0
2        0     0 DROP       all  --  *      *       0.0.0.0/0            165.154.6.81
3        0     0 DROP       all  --  *      *       165.154.6.81         0.0.0.0/0
4        0     0 DROP       all  --  *      *       0.0.0.0/0            202.79.172.38
5        0     0 DROP       all  --  *      *       202.79.172.38        0.0.0.0/0
6        0     0 DROP       tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            tcp dpt:443 STRING match  "testin.cn" ALGO name bm TO 512
7        0     0 DROP       udp  --  *      *       0.0.0.0/0            0.0.0.0/0            udp dpt:53 STRING match  "|09616d617a6f6e61777303636f6d|" ALGO name bm TO 65535 ICASE
8        0     0 DROP       tcp  --  *      *       0.0.0.0/0            0.0.0.0/0            tcp dpt:80 STRING match  "Host: amazonaws.com" ALGO name bm TO 65535 ICASE
9        0     0 forwarding_rule all  --  *      *       0.0.0.0/0            0.0.0.0/0
''';
      final rules = FirewallService.parseRules(text);
      final parsed = FirewallService.parseLiveRules(rules);
      expect(parsed.targets.map((t) => t.ip).toSet(), {'165.154.6.81', '202.79.172.38'});
      expect(parsed.domains.map((d) => d.domain).toSet(), {'testin.cn', 'amazonaws.com'});
      final testin = parsed.domains.firstWhere((d) => d.domain == 'testin.cn');
      expect(testin.blockHttps, isTrue);
      final aws = parsed.domains.firstWhere((d) => d.domain == 'amazonaws.com');
      expect(aws.blockDns, isTrue);
      expect(aws.blockHttp, isTrue);
    });

    test('mergeParseResults 合并配置与现网', () {
      final file = FirewallService.parsePersistenceConfig('''
# >>> xrf managed block
# --- 165.154.6.81 # 外网
iptables -I FORWARD 1 -s 165.154.6.81 -j DROP
# <<< xrf managed block end <<<
''');
      final live = FirewallService.parseLiveRules([
        LiveRule(
          chain: 'FORWARD',
          lineNumber: 1,
          target: 'DROP',
          source: '202.79.172.38',
          destination: '0.0.0.0/0',
          packets: 0,
          bytes: 0,
          raw: 'all -- in=* out=* 202.79.172.38 -> 0.0.0.0/0',
        ),
      ]);
      final merged = FirewallService.mergeParseResults([file, live]);
      expect(merged.targets.map((t) => t.ip).toSet(), {'165.154.6.81', '202.79.172.38'});
      expect(merged.targets.firstWhere((t) => t.ip == '165.154.6.81').note, '外网');
    });
  });
}
