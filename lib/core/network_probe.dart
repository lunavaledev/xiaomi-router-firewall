/// 跨平台默认网关探测与局域网探测。
///
/// 在 VPN / Clash / Surge 等开启时，系统默认路由常落在 tun/utun 上，
/// 其网关（如 198.18.0.1）并非局域网路由器。本模块优先取物理网卡上的
/// 默认网关，并显式过滤虚拟网卡与伪 IP 段。
library;

import 'dart:io';

class LocalIface {
  LocalIface(
    this.name,
    this.address,
    this.mac, {
    this.virtual = false,
  });

  final String name;
  final String address;
  final String mac;

  /// 是否为 TUN/VPN/桥接等虚拟接口。
  final bool virtual;
}

/// 解析到的候选默认网关。
class GatewayHit {
  GatewayHit(this.ip, {this.iface = '', this.source = ''});

  final String ip;
  final String iface;
  final String source;
}

class NetworkProbe {
  /// Windows Get-NetAdapter 结果缓存（别名小写 → 是否虚拟）。
  static final Map<String, bool> _winVirtualByAlias = {};
  static DateTime? _winHintsAt;
  static const _winHintsTtl = Duration(seconds: 30);
  static Future<void>? _winHintsInflight;

  /// 执行系统命令并返回 stdout（失败返回空串）。
  static Future<String> _run(String exe, List<String> args,
      {Duration timeout = const Duration(seconds: 8)}) async {
    try {
      final r = await Process.run(exe, args).timeout(timeout);
      return '${r.stdout ?? ''}';
    } catch (_) {
      return '';
    }
  }

  /// 用 Get-NetAdapter 刷新 Windows 虚拟网卡标记缓存。
  static Future<void> _refreshWindowsAdapterHints({bool force = false}) async {
    if (!Platform.isWindows) return;
    final now = DateTime.now();
    if (!force &&
        _winHintsAt != null &&
        now.difference(_winHintsAt!) < _winHintsTtl &&
        _winVirtualByAlias.isNotEmpty) {
      return;
    }
    final inflight = _winHintsInflight;
    if (inflight != null) {
      await inflight;
      return;
    }
    final future = () async {
      final out = await _run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r"""
Get-NetAdapter -ErrorAction SilentlyContinue |
  ForEach-Object {
    $v = [bool]($_.Virtual -or -not $_.HardwareInterface)
    "{0}`t{1}" -f $_.Name, $v
  }
""",
      ], timeout: const Duration(seconds: 15));
      if (out.trim().isEmpty) return;
      final next = <String, bool>{};
      for (final line in out.split(RegExp(r'\r?\n'))) {
        final cols = line.trim().split('\t');
        if (cols.length < 2) continue;
        final alias = cols[0].trim();
        if (alias.isEmpty) continue;
        final raw = cols[1].trim().toLowerCase();
        final virtual = raw == 'true' || raw == '1';
        next[alias.toLowerCase()] = virtual;
      }
      if (next.isEmpty) return;
      _winVirtualByAlias
        ..clear()
        ..addAll(next);
      _winHintsAt = DateTime.now();
    }();
    _winHintsInflight = future;
    try {
      await future;
    } finally {
      if (identical(_winHintsInflight, future)) {
        _winHintsInflight = null;
      }
    }
  }

  /// 虚拟 / VPN / 隧道类网卡判定：Windows 优先系统标记，否则名字启发式。
  static bool isVirtualIface(String? name) {
    if (name == null || name.trim().isEmpty) return false;
    final n = name.trim().toLowerCase();

    final cached = _winVirtualByAlias[n];
    if (cached != null) return cached;

    return _isVirtualIfaceByName(n);
  }

  /// 虚拟 / VPN / 隧道类网卡名判定（跨平台启发式兜底）。
  static bool _isVirtualIfaceByName(String n) {
    const prefixes = [
      'utun',
      'tun',
      'tap',
      'wg',
      'ppp',
      'ipsec',
      'awdl',
      'llw',
      'gif',
      'stf',
      'anpi',
      'ap',
      'veth',
      'docker',
      'vmnet',
      'vboxnet',
      'virbr',
      'zt',
      'tailscale',
      'nebula',
      'ham',
      'cni',
      'flannel',
      'cali',
      'vxlan',
    ];
    for (final p in prefixes) {
      if (n == p || n.startsWith(p)) return true;
    }

    if (n.startsWith('br-') || n.startsWith('bridge')) return true;

    const needles = [
      'wintun',
      'wireguard',
      'openvpn',
      'tap-windows',
      'vpn',
      'tunnel',
      'clash',
      'meta',
      'sing-box',
      'singbox',
      'surge',
      'v2ray',
      'xray',
      'shadowsocks',
      'zerotier',
      'tailscale',
      'nordlynx',
      'hyper-v',
      'hyperv',
      'vethernet',
      'teredo',
      'isatap',
      'loopback',
      'vmware',
      'vmnet',
      'mihomo',
    ];
    for (final k in needles) {
      if (n.contains(k)) return true;
    }
    return false;
  }

  /// 是否像物理有线/无线网卡。
  static bool isPhysicalIface(String? name) {
    if (name == null || name.trim().isEmpty) return false;
    if (isVirtualIface(name)) return false;
    final n = name.trim().toLowerCase();
    return RegExp(r'^(en\d+|eth\d*|wlan\d*|wl\w*|wifi|wi-fi|em\d+|eno\d+|ens\d+|enp\S+|wlp\S+|bond\d+)').hasMatch(n) ||
        RegExp(r'^(ethernet|wi-?fi|无线|以太网|本地连接)', unicode: true).hasMatch(n);
  }

  /// 基础 IPv4 可用性（排除环回 / 链路本地 / 组播）。
  static bool _usable(String? ip) {
    if (ip == null) return false;
    final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(ip.trim());
    if (m == null) return false;
    final octets = [1, 2, 3, 4].map((i) => int.parse(m.group(i)!)).toList();
    if (octets.any((o) => o < 0 || o > 255)) return false;
    final a = octets[0];
    final b = octets[1];
    if (a == 0 || a == 127) return false;
    if (a == 169 && b == 254) return false;
    if (a >= 224) return false;
    return true;
  }

  /// 可作为「局域网路由器」的网关：排除 Fake-IP / 伪网关段。
  static bool isLanGateway(String? ip) {
    if (!_usable(ip)) return false;
    final m = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$').firstMatch(ip!.trim())!;
    final a = int.parse(m.group(1)!);
    final b = int.parse(m.group(2)!);
    // Clash / Surge Fake-IP 常用 198.18.0.0/15
    if (a == 198 && (b == 18 || b == 19)) return false;
    return true;
  }

  /// 从多个候选中选出最可能的局域网路由器网关。
  static GatewayHit? pickBestGateway(Iterable<GatewayHit> hits) {
    final list = hits.where((h) => isLanGateway(h.ip)).toList();
    if (list.isEmpty) return null;

    int score(GatewayHit h) {
      var s = 0;
      if (isPhysicalIface(h.iface)) s += 100;
      if (isVirtualIface(h.iface)) s -= 200;
      final ip = h.ip;
      if (ip.startsWith('192.168.')) s += 30;
      if (ip.startsWith('10.')) s += 20;
      final m = RegExp(r'^172\.(\d+)\.').firstMatch(ip);
      if (m != null) {
        final n = int.parse(m.group(1)!);
        if (n >= 16 && n <= 31) s += 20;
      }
      if (ip.endsWith('.1') || ip.endsWith('.254')) s += 5;
      return s;
    }

    list.sort((a, b) => score(b).compareTo(score(a)));
    final best = list.first;
    if (isVirtualIface(best.iface)) return null;
    return best;
  }

  /// 获取当前系统默认 IPv4 网关（已过滤 TUN）。
  static Future<String?> defaultGateway() async {
    final hit = await defaultGatewayDetailed();
    return hit?.ip;
  }

  /// 带网卡与来源信息的默认网关探测。
  static Future<GatewayHit?> defaultGatewayDetailed() async {
    if (Platform.isMacOS) return _gatewayMac();
    if (Platform.isWindows) return _gatewayWindows();
    return _gatewayLinux();
  }

  static Future<GatewayHit?> _gatewayMac() async {
    final hits = <GatewayHit>[];

    // 1) 按物理网卡做接口作用域查询，避免 VPN 劫持全局 default。
    final ifaces = await localInterfaces(includeVirtual: false);
    final seen = <String>{};
    for (final iface in ifaces) {
      if (!seen.add(iface.name)) continue;
      final out = await _run('/sbin/route', ['-n', 'get', '-ifscope', iface.name, 'default']);
      final gw = RegExp(r'gateway:\s*(\S+)').firstMatch(out)?.group(1);
      final ifn = RegExp(r'interface:\s*(\S+)').firstMatch(out)?.group(1) ?? iface.name;
      if (isLanGateway(gw) && !isVirtualIface(ifn)) {
        hits.add(GatewayHit(gw!.trim(), iface: ifn, source: 'route-ifscope'));
      }
    }

    // 2) 全局 default（仅当落在物理网卡时采纳）。
    final global = await _run('/sbin/route', ['-n', 'get', 'default']);
    final gGw = RegExp(r'gateway:\s*(\S+)').firstMatch(global)?.group(1);
    final gIf = RegExp(r'interface:\s*(\S+)').firstMatch(global)?.group(1) ?? '';
    if (isLanGateway(gGw) && !isVirtualIface(gIf)) {
      hits.add(GatewayHit(gGw!.trim(), iface: gIf, source: 'route-default'));
    }

    // 3) netstat 多默认路由兜底。
    final ns = await _run('netstat', ['-rn', '-f', 'inet']);
    for (final line in ns.split('\n')) {
      final cols = line.trim().split(RegExp(r'\s+'));
      if (cols.length >= 4 && cols[0] == 'default' && isLanGateway(cols[1])) {
        final ifn = cols.last;
        if (!isVirtualIface(ifn)) {
          hits.add(GatewayHit(cols[1], iface: ifn, source: 'netstat'));
        }
      }
    }

    return pickBestGateway(hits);
  }

  static Future<GatewayHit?> _gatewayLinux() async {
    final hits = <GatewayHit>[];

    var out = await _run('ip', ['-4', 'route', 'show', 'default']);
    for (final line in out.split('\n')) {
      final m = RegExp(r'default\s+via\s+(\S+)(?:\s+dev\s+(\S+))?').firstMatch(line);
      if (m == null) continue;
      final gw = m.group(1);
      final ifn = m.group(2) ?? '';
      if (isLanGateway(gw) && !isVirtualIface(ifn)) {
        hits.add(GatewayHit(gw!.trim(), iface: ifn, source: 'ip-route'));
      }
    }

    out = await _run('route', ['-n']);
    for (final line in out.split('\n')) {
      final cols = line.trim().split(RegExp(r'\s+'));
      if (cols.length >= 8 && cols.first == '0.0.0.0' && isLanGateway(cols[1])) {
        final ifn = cols[7];
        if (!isVirtualIface(ifn)) {
          hits.add(GatewayHit(cols[1], iface: ifn, source: 'route-n'));
        }
      }
    }

    if (hits.isEmpty) {
      final ifaces = await localInterfaces(includeVirtual: false);
      for (final i in ifaces) {
        if (!i.address.startsWith('192.168.') && !i.address.startsWith('10.')) continue;
        final parts = i.address.split('.');
        if (parts.length == 4) {
          hits.add(GatewayHit('${parts[0]}.${parts[1]}.${parts[2]}.1',
              iface: i.name, source: 'guess-.1'));
        }
      }
    }

    return pickBestGateway(hits);
  }

  static Future<GatewayHit?> _gatewayWindows() async {
    final hits = <GatewayHit>[];
    await _refreshWindowsAdapterHints();

    final ps = await _run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r"""
Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
  Sort-Object RouteMetric, InterfaceMetric |
  ForEach-Object { "{0}`t{1}`t{2}" -f $_.NextHop, $_.InterfaceAlias, $_.RouteMetric }
""",
    ], timeout: const Duration(seconds: 15));

    for (final line in ps.split(RegExp(r'\r?\n'))) {
      final cols = line.trim().split('\t');
      if (cols.length < 2) continue;
      final gw = cols[0].trim();
      final alias = cols[1].trim();
      if (isLanGateway(gw) && !isVirtualIface(alias)) {
        hits.add(GatewayHit(gw, iface: alias, source: 'Get-NetRoute'));
      }
    }

    final out = await _run('route', ['print', '-4', '0.0.0.0']);
    for (final line in out.split(RegExp(r'\r?\n'))) {
      final cols = line.trim().split(RegExp(r'\s+'));
      if (cols.length >= 5 && cols[0] == '0.0.0.0' && cols[1] == '0.0.0.0' && isLanGateway(cols[2])) {
        final ifIdxOrName = cols.length >= 6 ? cols[5] : '';
        if (!isVirtualIface(ifIdxOrName)) {
          hits.add(GatewayHit(cols[2], iface: ifIdxOrName, source: 'route-print'));
        }
      }
    }

    return pickBestGateway(hits);
  }

  /// 本地网卡信息（用于展示与同网段推断）。
  static Future<List<LocalIface>> localInterfaces({bool includeVirtual = true}) async {
    final list = <LocalIface>[];
    try {
      if (Platform.isWindows) {
        await _refreshWindowsAdapterHints();
      }
      final nis = await NetworkInterface.list(includeLoopback: false, type: InternetAddressType.IPv4);
      for (final ni in nis) {
        final virtual = isVirtualIface(ni.name);
        if (!includeVirtual && virtual) continue;
        for (final a in ni.addresses) {
          if (!_usable(a.address) && !isLanGateway(a.address)) continue;
          list.add(LocalIface(ni.name, a.address, '-', virtual: virtual));
        }
      }
    } catch (_) {}
    list.sort((a, b) {
      final va = a.virtual ? 1 : 0;
      final vb = b.virtual ? 1 : 0;
      if (va != vb) return va - vb;
      return a.name.compareTo(b.name);
    });
    return list;
  }

  /// 探测某主机端口是否可连接。
  static Future<bool> portOpen(String host, int port,
      {Duration timeout = const Duration(milliseconds: 1000)}) async {
    try {
      final s = await Socket.connect(host, port, timeout: timeout);
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 自动定位小米路由器：物理网关优先，其次常见小米网关与 miwifi 域名。
  static Future<String?> locateRouter({List<String> extras = const []}) async {
    final hit = await defaultGatewayDetailed();
    final gw = hit?.ip;
    final candidates = <String>[
      ...extras.where(isLanGateway),
      ?gw,
      '192.168.31.1',
      '192.168.1.1',
    ];

    final seen = <String>{};
    final ordered = <String>[];
    for (final c in candidates) {
      final ip = c.trim();
      if (!isLanGateway(ip)) continue;
      if (seen.add(ip)) ordered.add(ip);
    }

    for (final c in ordered) {
      if (await portOpen(c, 22) || await portOpen(c, 23) || await portOpen(c, 80)) return c;
    }
    for (final name in ['miwifi.com', 'router.miwifi.com']) {
      try {
        final addr = await InternetAddress.lookup(name);
        if (addr.isNotEmpty && isLanGateway(addr.first.address)) return addr.first.address;
      } catch (_) {}
    }
    return gw;
  }

  /// 同网段扫描 22/23 端口（用于网关探测失败时人工挑选）。
  /// 仅基于物理网卡网段，避免扫到 VPN Fake-IP 段。
  static Future<List<String>> scanSubnet() async {
    final ifaces = await localInterfaces(includeVirtual: false);
    final base = ifaces.firstWhere(
      (i) => i.address.startsWith('192.168.') || i.address.startsWith('10.') || _isRfc1918_172(i.address),
      orElse: () => LocalIface('-', '', '-'),
    );
    if (base.address.isEmpty) return const [];
    final prefix = base.address.split('.').take(3).join('.');
    final found = <String>[];
    final batch = <Future<void>>[];
    for (var i = 1; i <= 254; i++) {
      final host = '$prefix.$i';
      batch.add(() async {
        if (await portOpen(host, 22, timeout: const Duration(milliseconds: 400)) ||
            await portOpen(host, 23, timeout: const Duration(milliseconds: 400))) {
          found.add(host);
        }
      }());
      if (batch.length >= 48) {
        await Future.wait(batch);
        batch.clear();
      }
    }
    await Future.wait(batch);
    found.sort((a, b) => _ipNum(a).compareTo(_ipNum(b)));
    return found;
  }

  static bool _isRfc1918_172(String ip) {
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(ip);
    if (m == null) return false;
    final n = int.parse(m.group(1)!);
    return n >= 16 && n <= 31;
  }

  static int _ipNum(String ip) =>
      ip.split('.').fold<int>(0, (s, p) => (s << 8) + (int.tryParse(p) ?? 0));
}
