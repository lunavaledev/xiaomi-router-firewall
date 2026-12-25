/// 应用全局状态（ChangeNotifier），协调 UI 与防火墙业务层。
library;

import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/network_probe.dart';
import '../core/remote_session.dart';
import '../models/models.dart';
import '../services/app_update_service.dart';
import '../services/conntrack_service.dart';
import '../services/domain_string_rules.dart';
import '../services/firewall_service.dart';
import '../services/hit_log_history.dart';
import '../services/hit_monitor.dart';
import '../services/hit_packet_log.dart';
import '../services/launch_at_startup.dart';
import '../services/state_store.dart';
import '../services/system_notifier.dart';
import '../services/wan_public_ip_history.dart';
import '../services/wan_uptime_history.dart';

/// UI 切片通知源：只 bump 关心该切片的子树，避免 1s 刷新整树闪烁。
class UiTick extends ChangeNotifier {
  void bump() => notifyListeners();
}

class AppController extends ChangeNotifier {
  AppController(this._store);

  final StateStore _store;

  /// 连接 / 健康 / busy / 错误 / profile。
  final UiTick sessionTick = UiTick();

  /// 防火墙快照（规则、命中计数、型号等）。
  final UiTick snapshotTick = UiTick();

  /// 本地封禁目标列表增删改。
  final UiTick targetsTick = UiTick();

  /// 运行日志。
  final UiTick logTick = UiTick();

  /// 本地命中日志。
  final UiTick hitLogTick = UiTick();

  /// WAN 口实时速率。
  final UiTick wanTick = UiTick();

  /// 连接跟踪（nf_conntrack）只读快照。
  final UiTick conntrackTick = UiTick();

  /// GitHub 版本检查 / 下载进度。
  final UiTick updateTick = UiTick();
  final AppUpdateService updater = AppUpdateService();
  String currentVersion = '';
  AppRelease? latestRelease;
  String? updateError;
  bool checkingUpdate = false;
  bool downloadingUpdate = false;
  int updateReceivedBytes = 0;
  int updateTotalBytes = 0;

  bool get updateAvailable {
    final latest = latestRelease;
    if (latest == null || currentVersion.isEmpty) return false;
    return AppUpdateService.compareVersions(latest.version, currentVersion) > 0;
  }

  ReleaseAsset? get updateAsset {
    final latest = latestRelease;
    if (latest == null) return null;
    return AppUpdateService.pickAsset(latest.assets);
  }

  /// 开机自启动（与版本信息同属「本机软件」，复用 updateTick 刷新）。
  final LaunchAtStartup _autostart = LaunchAtStartup();
  bool get launchAtStartupSupported => _autostart.isSupported;
  bool launchAtStartup = false;
  bool launchAtStartupBusy = false;

  Future<void> setLaunchAtStartup(bool enabled) async {
    if (launchAtStartupBusy) return;
    launchAtStartupBusy = true;
    updateTick.bump();
    try {
      await _autostart.setEnabled(enabled);
      log('[SYS] 开机启动已${enabled ? '开启' : '关闭'}');
    } catch (e) {
      log('[SYS] 设置开机启动失败：$e');
      rethrow;
    } finally {
      launchAtStartup = await _autostart.isEnabled();
      launchAtStartupBusy = false;
      updateTick.bump();
    }
  }

  Future<void> _loadLaunchAtStartup() async {
    await _autostart.refreshIfEnabled();
    launchAtStartup = await _autostart.isEnabled();
    updateTick.bump();
  }

  // ---- 配置
  ConnectionProfile profile = ConnectionProfile(
    host: '192.168.31.1',
    port: 22,
    username: 'root',
    password: '',
    transport: Transport.ssh,
  );

  List<BlockTarget> targets = [];
  List<DomainBlock> domains = [];
  final List<String> logs = [];

  // ---- 会话
  RemoteSession? _session;
  FirewallService? _fw;
  ConntrackService? _ct;
  Snapshot? snapshot;

  /// 连接跟踪快照（只读）；条目较多，不跟 1s 防火墙刷新绑死。
  ConntrackSnapshot? conntrack;
  ConntrackStats? conntrackStats;
  bool conntrackLoading = false;
  String? lastConntrackError;
  bool _conntrackInFlight = false;
  OperationReport? lastReport;
  bool busy = false;
  String? statusMessage;
  String? lastError;

  /// 后台快照同步中（不占用 busy，不冻结按钮）。
  bool syncing = false;

  /// 轻量健康检查状态。
  HealthState health = HealthState.unknown;
  DateTime? lastHealthAt;
  DateTime? lastAutoRefreshAt;
  String? healthDetail;
  int healthFailStreak = 0;

  /// 自动刷新周期（始终开启）。
  Duration autoRefreshInterval = const Duration(seconds: 1);

  /// 运行日志页「动态查看」开启时：静默轮询也输出远程命令与结果。
  bool logRemoteCommands = false;

  /// 仅在注视 UI 且开启动态日志时回显远程命令。
  bool get echoRemoteCommands => logRemoteCommands && uiAttentive;

  Timer? _autoRefreshTimer;
  Timer? _logNotifyTimer;
  bool _refreshInFlight = false;
  bool _reconnectInFlight = false;
  bool _logNotifyPending = false;

  /// 上一份快照内容指纹：规则/计数未变则跳过 UI notify。
  String? _lastSnapshotFp;

  /// 轻量刷新计数：每 N 次夹一次全量快照，刷新型号/ARP/接口。
  int _lightRefreshStreak = 0;
  static const int _fullRefreshEvery = 30;

  /// 命中增量 → 系统通知（同目标 30s 节流）；精确 SRC/DST 来自内核 LOG。
  final HitMonitor _hitMonitor = HitMonitor();
  final SystemNotifier _notifier = SystemNotifier();
  final HitLogHistory hitLogs = HitLogHistory();
  final HitPacketLogDeduper _hitPacketDeduper = HitPacketLogDeduper();
  bool _hitPacketLogPrimed = false;

  /// WAN 实时速率（字节/秒）；首次采样后才 ready。
  String wanIface = '';
  String wanIp = '';
  double wanRxBps = 0;
  double wanTxBps = 0;
  bool wanSpeedReady = false;
  int? _prevWanRx;
  int? _prevWanTx;
  DateTime? _prevWanAt;

  /// 两次公网探测之间的峰值速率，写入历史时代表该时段网速。
  double? _intervalPeakRx;
  double? _intervalPeakTx;
  double _intervalPeakTotal = -1;

  /// 近 24h 公网连通采样。
  final WanUptimeHistory wanUptime = WanUptimeHistory();
  final UiTick wanUptimeTick = UiTick();
  Timer? _wanProbeTimer;
  bool _wanProbeInFlight = false;
  bool? lastPublicOnline;

  /// 公网出口 IP（探测 / WAN 口公网地址）；变化写入 [wanPublicIpHistory]。
  final WanPublicIpHistory wanPublicIpHistory = WanPublicIpHistory();
  String publicIp = '';
  bool _publicIpProbeInFlight = false;
  DateTime? _lastPublicIpProbeAt;
  static const _publicIpProbeEvery = Duration(seconds: 60);

  /// 公网历史图 UI 节流（探测与落库仍按 5s；图表不必每次重绘）。
  static const _wanUptimeUiEvery = Duration(seconds: 15);
  DateTime? _lastWanUptimeUiAt;

  /// busy 期间积压的自动下发请求（合并为一次）。
  bool _pendingSync = false;
  final List<BlockTarget> _pendingRemoved = [];
  final List<DomainBlock> _pendingRemovedDomains = [];
  String _pendingReason = '列表已更新';

  /// 修改 / 应用等轻量下发：不占 busy、不冻按钮，串行排队避免抢 SSH。
  Future<void> _bgOpChain = Future<void>.value();
  int _bgOpDepth = 0;

  /// 后台修改/应用进行中（状态栏可显示，但不禁用列表按钮）。
  bool get backgroundWorking => _bgOpDepth > 0;

  bool get connected => _session?.isConnected ?? false;

  /// 局域网在线设备数（邻居表估算）。
  int get onlineDeviceCount =>
      FirewallService.countOnlineDevices(snapshot?.arpTable ?? '');

  String get healthLabel {
    switch (health) {
      case HealthState.unknown:
        return connected ? '待检查' : '未连接';
      case HealthState.healthy:
        return '健康';
      case HealthState.degraded:
        return '不稳定';
      case HealthState.down:
        return '断线';
    }
  }

  // ------------------------------------------------------------------ 初始化

  Future<void> init() async {
    final state = await _store.load();
    if (state.profiles.isNotEmpty) profile = state.profiles.first;
    targets = state.targets;
    domains = state.domains;
    await wanUptime.load();
    await wanPublicIpHistory.load();
    await hitLogs.load();
    publicIp = wanPublicIpHistory.currentIp;
    wanUptimeTick.bump();
    hitLogTick.bump();
    // 本机列表为空时不预填示例目标：优先等连接成功后从路由器
    // /etc/firewall.user 受管块回填（换机 / 清本地数据场景）。
    // 有保存凭据则启动自动连接；否则仅探测网关
    if (profile.password.trim().isNotEmpty && profile.host.trim().isNotEmpty) {
      unawaited(_bootstrapConnect());
    } else if (profile.autoDetectGateway) {
      unawaited(refreshGateway(silent: true));
    }
    // 提前申请通知权限，避免首次命中时才弹系统对话框
    unawaited(_notifier.ensurePermission());
    unawaited(checkForUpdate(silent: true));
    unawaited(_loadLaunchAtStartup());
    _emitSession();
    _emitTargets();
  }

  /// 是否正在注视 UI。为 false 时跳过界面 tick，后台仍轮询/筛命中/系统通知。
  bool uiAttentive = true;

  void setUiAttentive(bool value) {
    if (uiAttentive == value) return;
    uiAttentive = value;
    if (!value) return;
    // 回到前台：一次性把后台期间累积状态刷到界面。
    sessionTick.bump();
    snapshotTick.bump();
    targetsTick.bump();
    logTick.bump();
    hitLogTick.bump();
    wanTick.bump();
    wanUptimeTick.bump();
    conntrackTick.bump();
    updateTick.bump();
  }

  void _emitHitLogs() {
    if (!uiAttentive) return;
    hitLogTick.bump();
  }

  void _emitSession() {
    if (!uiAttentive) return;
    sessionTick.bump();
  }

  void _emitSnapshot() {
    if (!uiAttentive) return;
    snapshotTick.bump();
  }

  void _emitTargets() {
    if (!uiAttentive) return;
    targetsTick.bump();
  }

  void _emitLogs() {
    if (!uiAttentive) return;
    logTick.bump();
  }

  void _emitWan() {
    if (!uiAttentive) return;
    wanTick.bump();
  }

  void _emitConntrack() {
    if (!uiAttentive) return;
    conntrackTick.bump();
  }

  void _clearConntrack() {
    conntrack = null;
    conntrackStats = null;
    lastConntrackError = null;
    conntrackLoading = false;
    _conntrackInFlight = false;
    _emitConntrack();
  }

  /// 业务写操作后同时刷新会话态与快照相关 UI。
  void _emitSessionAndSnapshot() {
    _emitSession();
    _emitSnapshot();
  }

  /// 启动后：可选探测网关 → 自动 SSH/Telnet 登录。
  Future<void> _bootstrapConnect() async {
    try {
      if (profile.autoDetectGateway) {
        await refreshGateway(silent: true);
      }
      if (profile.password.trim().isEmpty || profile.host.trim().isEmpty)
        return;
      log(
        '[NET] 启动自动连接 ${profile.transport.label} ${profile.host}:${profile.port}',
      );
      await connect();
    } catch (e) {
      log('[NET] 启动自动连接失败：$e');
    }
  }

  Future<void> persist() => _store.save(
    AppState(profiles: [profile], targets: targets, domains: domains),
  );

  void log(String line) {
    final stamp = DateTime.now().toIso8601String().substring(11, 19);
    logs.add('[$stamp] $line');
    if (logs.length > 3000) logs.removeRange(0, logs.length - 3000);
    // 仅通知日志切片，不触发侧栏/封禁表/规则表重建
    _scheduleLogNotify();
  }

  void clearLogs() {
    logs.clear();
    _emitLogs();
  }

  void _scheduleLogNotify() {
    if (_logNotifyTimer != null) {
      _logNotifyPending = true;
      return;
    }
    _emitLogs();
    _logNotifyTimer = Timer(const Duration(milliseconds: 250), () {
      _logNotifyTimer = null;
      if (_logNotifyPending) {
        _logNotifyPending = false;
        _emitLogs();
      }
    });
  }

  /// 把远程快照绑定到当前 profile；[prev] 用于轻量刷新时保留静态字段。
  Snapshot _bindSnapshot(Snapshot raw, {Snapshot? prev}) {
    final base = prev;
    return raw.copyWith(
      host: profile.host,
      transport: profile.transport,
      kernel: raw.kernel.isNotEmpty ? raw.kernel : (base?.kernel ?? ''),
      model: raw.model.isNotEmpty ? raw.model : (base?.model ?? ''),
      firewallUser: raw.firewallUser.isNotEmpty
          ? raw.firewallUser
          : (base?.firewallUser ?? ''),
      arpTable: raw.arpTable.isNotEmpty ? raw.arpTable : (base?.arpTable ?? ''),
      interfaces: raw.interfaces.isNotEmpty
          ? raw.interfaces
          : (base?.interfaces ?? ''),
      uptimeSeconds: raw.uptimeSeconds > 0
          ? raw.uptimeSeconds
          : (base?.uptimeSeconds ?? 0),
      serialNumber: raw.serialNumber.isNotEmpty
          ? raw.serialNumber
          : (base?.serialNumber ?? ''),
      wanIface: raw.wanIface.isNotEmpty ? raw.wanIface : (base?.wanIface ?? ''),
      wanIp: raw.wanIp.isNotEmpty ? raw.wanIp : (base?.wanIp ?? ''),
      wanRxBytes: raw.wanIface.isNotEmpty
          ? raw.wanRxBytes
          : (base?.wanRxBytes ?? 0),
      wanTxBytes: raw.wanIface.isNotEmpty
          ? raw.wanTxBytes
          : (base?.wanTxBytes ?? 0),
      // 每轮独立拉取，不沿用上一份
      hitLogText: raw.hitLogText,
    );
  }

  void _resetWanSpeed() {
    wanIface = '';
    wanIp = '';
    wanRxBps = 0;
    wanTxBps = 0;
    wanSpeedReady = false;
    lastPublicOnline = null;
    // publicIp / 历史保留跨会话；仅清探测节流。
    _lastPublicIpProbeAt = null;
    _prevWanRx = null;
    _prevWanTx = null;
    _prevWanAt = null;
    _intervalPeakRx = null;
    _intervalPeakTx = null;
    _intervalPeakTotal = -1;
    _emitWan();
  }

  /// 用相邻两次 WAN 字节计数换算实时上下行速率。
  /// 与底栏/侧栏展示粒度对齐，文案不变就不打 wanTick。
  static String _wanRateBucket(double bps) {
    final v = bps.isFinite && bps > 0 ? bps : 0.0;
    if (v < 1000) return '${v.round()}B';
    if (v < 1000 * 1000) return '${(v / 1000).toStringAsFixed(1)}K';
    if (v < 1000 * 1000 * 1000) {
      return '${(v / (1000 * 1000)).toStringAsFixed(2)}M';
    }
    return '${(v / (1000 * 1000 * 1000)).toStringAsFixed(2)}G';
  }

  void _updateWanSpeed(Snapshot s) {
    final iface = s.wanIface.trim();
    if (iface.isEmpty) return;

    final rx = s.wanRxBytes;
    final tx = s.wanTxBytes;
    final at = s.takenAt;
    final prevIface = wanIface;
    final prevIp = wanIp;
    final prevRx = _prevWanRx;
    final prevTx = _prevWanTx;
    final prevAt = _prevWanAt;
    final prevReady = wanSpeedReady;
    final prevRxBps = wanRxBps;
    final prevTxBps = wanTxBps;

    wanIface = iface;
    if (s.wanIp.trim().isNotEmpty) wanIp = s.wanIp.trim();
    _prevWanRx = rx;
    _prevWanTx = tx;
    _prevWanAt = at;
    _maybeRecordPublicIpFromWan(at);

    if (prevRx == null ||
        prevTx == null ||
        prevAt == null ||
        prevIface != iface) {
      wanSpeedReady = false;
      wanRxBps = 0;
      wanTxBps = 0;
      if (prevReady || prevIface != iface || prevIp != wanIp) _emitWan();
      return;
    }

    final dtMs = at.difference(prevAt).inMilliseconds;
    if (dtMs < 200) return;
    final dt = dtMs / 1000.0;
    final drx = rx - prevRx;
    final dtx = tx - prevTx;
    if (drx < 0 || dtx < 0) {
      // 计数器回绕或重启：下一轮重新采样
      wanSpeedReady = false;
      wanRxBps = 0;
      wanTxBps = 0;
      if (prevReady) _emitWan();
      return;
    }

    wanRxBps = drx / dt;
    wanTxBps = dtx / dt;
    wanSpeedReady = true;
    final total = wanRxBps + wanTxBps;
    if (total >= _intervalPeakTotal) {
      _intervalPeakTotal = total;
      _intervalPeakRx = wanRxBps;
      _intervalPeakTx = wanTxBps;
    }
    final metaChanged = prevIface != iface || prevIp != wanIp || !prevReady;
    final rateChanged =
        _wanRateBucket(prevRxBps) != _wanRateBucket(wanRxBps) ||
        _wanRateBucket(prevTxBps) != _wanRateBucket(wanTxBps);
    if (metaChanged || rateChanged) _emitWan();
  }

  /// 健康详情优先展示开机时长；不可用时回退为 [fallback]。
  String _uptimeDetail(Snapshot? snap, {String fallback = '已连接'}) {
    final sec = snap?.uptimeSeconds ?? 0;
    return sec > 0 ? formatUptime(sec) : fallback;
  }

  // ------------------------------------------------------------------ 网关

  Future<String?> refreshGateway({bool silent = false}) async {
    if (!silent) setBusy(true, '正在探测默认网关…');
    final gw = await NetworkProbe.locateRouter(extras: [profile.host]);
    if (gw != null) {
      profile.host = gw;
      if (!silent) log('[NET] 自动探测到网关：$gw');
    } else if (!silent) {
      log('[NET] 未能探测到网关，请手动填写路由器地址。');
    }
    if (!silent) setBusy(false);
    _emitSession();
    return gw;
  }

  Future<List<String>> scanSubnet() async {
    setBusy(true, '正在扫描同网段 SSH/Telnet 端口…');
    final hosts = await NetworkProbe.scanSubnet();
    log('[NET] 扫描完成，发现 ${hosts.length} 个候选：${hosts.join(", ")}');
    setBusy(false);
    return hosts;
  }

  // ------------------------------------------------------------------ 连接

  Future<bool> connect() async {
    setBusy(
      true,
      '正在连接 ${profile.transport.label} ${profile.host}:${profile.port} …',
    );
    lastError = null;
    try {
      _stopMonitors();
      // 等在途刷新/健康检查结束，再换会话
      for (var i = 0; i < 50 && _refreshInFlight; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await _session?.close();
      final s = createSession(
        profile,
        log: log,
        onFingerprint: (fp) {
          profile.hostFingerprint = fp;
          unawaited(persist());
        },
      );
      await s.connect();
      _session = s;
      _fw = FirewallService(s);
      _ct = ConntrackService(s);
      _clearConntrack();
      final snap = await _fw!.snapshot();
      snapshot = _bindSnapshot(snap);
      _lastSnapshotFp = _snapshotFingerprint(snapshot!);
      _lightRefreshStreak = 0;
      _resetWanSpeed();
      _updateWanSpeed(snapshot!);
      _primeHitBaseline(snapshot!);
      health = HealthState.healthy;
      healthDetail = _uptimeDetail(snapshot);
      lastHealthAt = DateTime.now();
      healthFailStreak = 0;
      _startMonitors();
      await _mergeListFromRouter(snapshot!);
      log('[OK] 已连接并读取防火墙状态，共 ${snap.rules.length} 条规则。');
      _emitSnapshot();
      return true;
    } catch (e) {
      lastError = '$e';
      health = HealthState.down;
      healthDetail = '$e';
      log('[ERR] $e');
      return false;
    } finally {
      setBusy(false);
    }
  }

  /// 退出前落盘（公网采样等）。可重复调用。
  Future<void> persistForShutdown() async {
    await wanUptime.flush();
    await wanPublicIpHistory.flush();
    await hitLogs.flush();
  }

  Future<void> clearHitLogs() async {
    await hitLogs.clear();
    _emitHitLogs();
  }

  Future<void> disconnect() async {
    _stopMonitors();
    await persistForShutdown();
    await _session?.close();
    _session = null;
    _fw = null;
    _ct = null;
    snapshot = null;
    _lastSnapshotFp = null;
    _hitMonitor.reset();
    _hitPacketDeduper.reset();
    _hitPacketLogPrimed = false;
    _resetWanSpeed();
    _clearConntrack();
    health = HealthState.unknown;
    healthDetail = null;
    healthFailStreak = 0;
    syncing = false;
    _emitSessionAndSnapshot();
  }

  Future<bool> ensureConnected() async => connected || await connect();

  /// 终端页：在当前 SSH 连接上打开交互式 shell。
  ///
  /// Telnet 暂不支持；调用方需处理异常。
  Future<SSHSession> openTerminalShell({int cols = 80, int rows = 24}) async {
    if (!await ensureConnected()) {
      throw Exception('未连接到路由器');
    }
    final s = _session;
    if (s is! SshRemoteSession) {
      throw Exception('终端目前仅支持 SSH（请将连接方式改为 SSH）');
    }
    return s.openShell(cols: cols, rows: rows);
  }

  /// 从路由器配置 + 现网 iptables 合并补齐本机封禁列表（只增不删、不覆盖已有备注）。
  ///
  /// 现网规则常比 `/etc/firewall.user` 更全（运行时下发后未完整持久化），
  /// 因此必须同时解析 Snapshot.rules。
  Future<({int addedIps, int addedDomains})> _mergeListFromRouter(
    Snapshot snap,
  ) async {
    final fromFile = FirewallService.parsePersistenceConfig(snap.firewallUser);
    final fromLive = FirewallService.parseLiveRules(snap.rules);
    final remote = FirewallService.mergeParseResults([fromFile, fromLive]);
    if (remote.isEmpty) {
      log('[NET] 路由器现网/配置中未解析到可同步的 IP/域名');
      return (addedIps: 0, addedDomains: 0);
    }

    var addedIps = 0;
    var addedDomains = 0;
    final byIp = {for (final t in targets) t.ip: t};
    for (final t in remote.targets) {
      final local = byIp[t.ip];
      if (local == null) {
        targets.add(t);
        byIp[t.ip] = t;
        addedIps++;
      } else {
        if (local.note.isEmpty && t.note.isNotEmpty) local.note = t.note;
        if (local.mac.isEmpty && t.mac.isNotEmpty) local.mac = t.mac;
        if (t.blockInput) local.blockInput = true;
      }
    }

    final byDomain = {
      for (final d in domains) DomainStringRules.normalize(d.domain): d,
    };
    for (final d in remote.domains) {
      final key = DomainStringRules.normalize(d.domain);
      final local = byDomain[key];
      if (local == null) {
        domains.add(d);
        byDomain[key] = d;
        addedDomains++;
      } else {
        if (local.note.isEmpty && d.note.isNotEmpty) local.note = d.note;
        if (d.blockDns) local.blockDns = true;
        if (d.blockHttp) local.blockHttp = true;
        if (d.blockHttps) local.blockHttps = true;
      }
    }

    if (addedIps > 0 || addedDomains > 0) {
      await persist();
      _emitTargets();
      log(
        '[OK] 已从路由器同步封禁列表：'
        '+IP $addedIps、+域名 $addedDomains'
        '（现网合计 IP ${remote.targets.length}、域名 ${remote.domains.length}）',
      );
    } else {
      log(
        '[NET] 本机列表已覆盖路由器现网目标'
        '（IP ${remote.targets.length}、域名 ${remote.domains.length}）',
      );
    }
    return (addedIps: addedIps, addedDomains: addedDomains);
  }

  /// 手动：刷新快照后从路由器现网/配置合并补齐本机列表。
  Future<void> syncListFromRouter() async {
    if (!await ensureConnected()) return;
    setBusy(true, '正在从路由器同步封禁列表…');
    try {
      for (var i = 0; i < 50 && _refreshInFlight; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await refreshSnapshot(silent: true, force: true);
      final snap = snapshot;
      if (snap == null) {
        log('[ERR] 无法读取路由器快照');
        return;
      }
      final result = await _mergeListFromRouter(snap);
      statusMessage = '已同步：+IP ${result.addedIps}、+域名 ${result.addedDomains}';
      _emitSession();
    } catch (e) {
      lastError = '$e';
      log('[ERR] 从路由器同步失败：$e');
    } finally {
      setBusy(false);
    }
  }

  // ------------------------------------------------------------------ 自动刷新 / 健康

  /// 清空 filter 表全部链的包/字节计数（iptables -Z）。
  Future<void> clearCounters() async {
    if (!await ensureConnected()) return;
    setBusy(true, '正在清空计数…');
    try {
      final r = await _session!.run('iptables -Z && echo ZERO_OK');
      log(
        r.combined.contains('ZERO_OK')
            ? '[OK] 已清空 iptables 计数'
            : '[WARN] 清空计数未确认成功：${r.combined}',
      );
      // 计数归零：重建基线，避免下一轮误报「新增命中」
      _hitMonitor.reset();
      await refreshSnapshot(silent: true, force: true);
    } catch (e) {
      lastError = '$e';
      log('[ERR] $e');
    } finally {
      setBusy(false);
    }
  }

  /// 读取现网规则的 `iptables -S` 参数体，供编辑对话框使用。
  Future<String> fetchLiveRuleArgs(LiveRule rule) async {
    if (!await ensureConnected()) {
      throw Exception('未连接路由器');
    }
    return _fw!.fetchRuleArgs(rule.chain, rule.lineNumber);
  }

  /// 按行号删除现网规则（仅运行时；防火墙重载可能恢复）。
  Future<bool> deleteLiveRule(LiveRule rule) async {
    if (!await ensureConnected()) return false;
    setBusy(true, '正在删除 ${rule.chain} #${rule.lineNumber} …');
    try {
      await _fw!.deleteLiveRule(rule.chain, rule.lineNumber);
      log(
        '[OK] 已删除 ${rule.chain} #${rule.lineNumber}  ${rule.target} ${rule.source}→${rule.destination}',
      );
      await refreshSnapshot(silent: true, force: true);
      return true;
    } catch (e) {
      lastError = '$e';
      log('[ERR] 删除规则失败：$e');
      return false;
    } finally {
      setBusy(false);
    }
  }

  /// 按行号替换现网规则参数（完整 `iptables -R` 参数体）。
  Future<bool> replaceLiveRule(LiveRule rule, String args) async {
    if (!await ensureConnected()) return false;
    setBusy(true, '正在修改 ${rule.chain} #${rule.lineNumber} …');
    try {
      await _fw!.replaceLiveRule(rule.chain, rule.lineNumber, args);
      log(
        '[OK] 已修改 ${rule.chain} #${rule.lineNumber}\n  iptables -R ${rule.chain} ${rule.lineNumber} $args',
      );
      await refreshSnapshot(silent: true, force: true);
      return true;
    } catch (e) {
      lastError = '$e';
      log('[ERR] 修改规则失败：$e');
      return false;
    } finally {
      setBusy(false);
    }
  }

  /// 在指定链新增一条运行时规则。[append]=false 插到链首，true 追加到链尾。
  Future<bool> insertLiveRule(
    String chain,
    String args, {
    bool append = false,
  }) async {
    if (!await ensureConnected()) return false;
    setBusy(true, append ? '正在追加到 $chain …' : '正在插入 $chain 链首 …');
    try {
      await _fw!.insertLiveRule(chain, args, append: append);
      final op = append ? '-A' : '-I';
      final pos = append ? '' : ' 1';
      log('[OK] 已新增规则\n  iptables $op $chain$pos $args');
      await refreshSnapshot(silent: true, force: true);
      return true;
    } catch (e) {
      lastError = '$e';
      log('[ERR] 新增规则失败：$e');
      return false;
    } finally {
      setBusy(false);
    }
  }

  /// 列表变更后自动下发到路由器。
  /// [removed] 需从现网卸下的旧目标（IP 变更、从列表移除、禁用）。
  /// busy 时不丢弃：合并入队，空闲后再下发。
  Future<void> _syncAfterListChange({
    List<BlockTarget> removed = const [],
    List<DomainBlock> removedDomains = const [],
    String reason = '列表已更新',
  }) async {
    if (busy) {
      _pendingSync = true;
      for (final t in removed) {
        if (!_pendingRemoved.any((e) => e.ip == t.ip)) _pendingRemoved.add(t);
      }
      for (final d in removedDomains) {
        final name = DomainStringRules.normalize(d.domain);
        if (!_pendingRemovedDomains.any(
          (e) => DomainStringRules.normalize(e.domain) == name,
        )) {
          _pendingRemovedDomains.add(d);
        }
      }
      _pendingReason = reason;
      log('[AUTO] 有操作进行中，已排队：$reason');
      return;
    }
    await _runPendingOrImmediate(
      removed: removed,
      removedDomains: removedDomains,
      reason: reason,
    );
  }

  Future<void> _flushPendingSync() async {
    if (!_pendingSync) {
      _pendingRemoved.clear();
      _pendingRemovedDomains.clear();
      return;
    }
    final removed = List<BlockTarget>.from(_pendingRemoved);
    final removedDomains = List<DomainBlock>.from(_pendingRemovedDomains);
    final reason = _pendingReason;
    _pendingSync = false;
    _pendingRemoved.clear();
    _pendingRemovedDomains.clear();
    await _runPendingOrImmediate(
      removed: removed,
      removedDomains: removedDomains,
      reason: '排队：$reason',
    );
  }

  Future<void> _runPendingOrImmediate({
    required List<BlockTarget> removed,
    List<DomainBlock> removedDomains = const [],
    required String reason,
    bool freezeUi = true,
  }) async {
    if (!await ensureConnected()) {
      log('[AUTO] 未连接，仅保存本地；连接后请手动应用或再次修改');
      return;
    }
    if (freezeUi) setBusy(true, '正在自动应用：$reason');
    try {
      OperationReport? report;
      if (removed.isNotEmpty || removedDomains.isNotEmpty) {
        report = await _fw!.removeAll(
          removed,
          remaining: targets,
          removedDomains: removedDomains,
          remainingDomains: domains,
        );
      }
      final enabled = targets.where((e) => e.enabled).toList();
      final enabledDomains = domains.where((e) => e.enabled).toList();
      if (enabled.isNotEmpty ||
          enabledDomains.isNotEmpty ||
          (removed.isEmpty && removedDomains.isEmpty)) {
        // 把刚删除的目标继续传给 applyAll，防止 firewall reload 把残留行加回
        report = await _fw!.applyAll(
          targets,
          domains: domains,
          extraStripIps: removed.map((t) => t.ip),
          extraStripMacs: removed.map((t) => t.mac),
          extraStripDomains: removedDomains.map((d) => d.domain),
        );
      } else if (report != null) {
        // 仅解封、无启用目标：再同步一次空持久化块
        report = await _fw!.syncPersistence(targets, domains: domains);
      }
      if (report != null) {
        lastReport = report;
        snapshot = report.snapshot ?? snapshot;
        if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
        log('[AUTO] $reason\n${report.toPlainText()}');
        _emitSnapshot();
      }
    } catch (e) {
      lastError = '$e';
      log('[AUTO][ERR] $e');
    } finally {
      if (freezeUi) setBusy(false);
    }
  }

  /// 修改/应用后台串行执行：更新状态栏文案，但不置 busy、不冻按钮。
  Future<void> _enqueueBackground(String msg, Future<void> Function() work) {
    final done = Completer<void>();
    _bgOpChain = _bgOpChain.catchError((_) {}).then((_) async {
      _bgOpDepth++;
      statusMessage = msg;
      lastError = null;
      _emitSession();
      try {
        for (var i = 0; i < 80 && (busy || _refreshInFlight); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        if (!connected || _fw == null) {
          log('[AUTO] 未连接，后台任务跳过：$msg');
          return;
        }
        await work();
      } catch (e) {
        lastError = '$e';
        log('[ERR] $e');
      } finally {
        _bgOpDepth--;
        if (_bgOpDepth == 0 && !busy) statusMessage = null;
        _emitSession();
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  void _startMonitors() {
    _stopMonitors();
    _autoRefreshTimer = Timer.periodic(autoRefreshInterval, (_) {
      unawaited(refreshSnapshot(silent: true, force: false));
    });
    _wanProbeTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_probePublicOnline());
    });
    unawaited(_probePublicOnline());
  }

  void _stopMonitors() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
    _wanProbeTimer?.cancel();
    _wanProbeTimer = null;
  }

  /// 探测路由器能否访问公网（ping 阿里 DNS，约每 5 秒），写入 24h 历史。
  Future<void> _probePublicOnline() async {
    if (_wanProbeInFlight ||
        !connected ||
        _fw == null ||
        busy ||
        _reconnectInFlight) {
      return;
    }
    _wanProbeInFlight = true;
    try {
      final r = await _session!.run(
        r'ping -c 1 -W 2 223.5.5.5 >/dev/null 2>&1; echo $?',
        silent: !echoRemoteCommands,
        timeout: const Duration(seconds: 6),
      );
      final code = r.combined.trim().split(RegExp(r'\s+')).last;
      _onPublicProbeResult(code == '0');
    } catch (_) {
      _onPublicProbeResult(false);
    } finally {
      _wanProbeInFlight = false;
    }
  }

  void _onPublicProbeResult(bool online) {
    final changed = lastPublicOnline != online;
    lastPublicOnline = online;
    final rx = _intervalPeakRx ?? (wanSpeedReady ? wanRxBps : null);
    final tx = _intervalPeakTx ?? (wanSpeedReady ? wanTxBps : null);
    wanUptime.record(DateTime.now(), online: online, rxBps: rx, txBps: tx);
    _intervalPeakRx = null;
    _intervalPeakTx = null;
    _intervalPeakTotal = -1;
    // 平时节流落盘；关闭/退出走 flush。
    unawaited(wanUptime.save());

    if (online) {
      unawaited(_probePublicIp());
    }

    if (!uiAttentive) return;
    final now = DateTime.now();
    final dueUi =
        _lastWanUptimeUiAt == null ||
        now.difference(_lastWanUptimeUiAt!) >= _wanUptimeUiEvery;
    if (changed || dueUi) {
      _lastWanUptimeUiAt = now;
      wanUptimeTick.bump();
    }
    if (changed) _emitWan();
  }

  /// WAN 口已是公网地址时，直接记入变化历史（免 HTTP 探测）。
  void _maybeRecordPublicIpFromWan(DateTime at) {
    final candidate = WanPublicIpHistory.publicLookingIp(wanIp);
    if (candidate == null) return;
    _applyPublicIp(at, candidate);
  }

  /// 经路由器出口探测真实公网 IPv4（约 60 秒一次）。
  Future<void> _probePublicIp({bool force = false}) async {
    if (_publicIpProbeInFlight || !connected || _session == null) return;
    if (busy || _reconnectInFlight) return;
    final now = DateTime.now();
    if (!force &&
        _lastPublicIpProbeAt != null &&
        now.difference(_lastPublicIpProbeAt!) < _publicIpProbeEvery) {
      return;
    }
    _publicIpProbeInFlight = true;
    _lastPublicIpProbeAt = now;
    try {
      final r = await _session!.run(
        r'''
_found=""
for _u in "http://4.ipw.cn" "http://ipv4.icanhazip.com" "http://ip.sb"; do
  _ip=$(uclient-fetch -qO- -T 3 "$_u" 2>/dev/null) \
    || _ip=$(wget -qO- -T 3 "$_u" 2>/dev/null) \
    || _ip=$(curl -4 -fsS --max-time 3 "$_u" 2>/dev/null) \
    || _ip=""
  _ip=$(printf '%s' "$_ip" | tr -d '\r\n\t ')
  case "$_ip" in
    [0-9]*.[0-9]*.[0-9]*.[0-9]*) _found="$_ip"; break ;;
  esac
done
printf '%s\n' "$_found"
''',
        silent: !echoRemoteCommands,
        timeout: const Duration(seconds: 12),
      );
      final ip = WanPublicIpHistory.parseProbeOutput(r.combined);
      if (ip != null) {
        _applyPublicIp(DateTime.now(), ip);
      }
    } catch (_) {
      // 探测失败时保留上次公网 IP。
    } finally {
      _publicIpProbeInFlight = false;
    }
  }

  void _applyPublicIp(DateTime at, String ip) {
    final changed = wanPublicIpHistory.record(at, ip);
    if (publicIp != ip) {
      publicIp = ip;
      _emitWan();
      wanUptimeTick.bump();
    }
    if (changed) {
      unawaited(wanPublicIpHistory.save());
      wanUptimeTick.bump();
    }
  }

  /// 规则内容指纹（忽略 takenAt）：未变则跳过整树 rebuild。
  static String _snapshotFingerprint(Snapshot s) {
    final b = StringBuffer('${s.rules.length}|${s.chains.join(',')}');
    for (final r in s.rules) {
      b.write(
        '|${r.chain}:${r.lineNumber}:${r.target}:${r.source}:${r.destination}:${r.packets}:${r.bytes}',
      );
    }
    b.write(
      '#${s.firewallUser.hashCode}#${s.arpTable.hashCode}#${s.interfaces.hashCode}#${s.kernel.hashCode}#${s.model.hashCode}',
    );
    return b.toString();
  }

  Future<void> _softReconnect({bool force = false}) async {
    if (_reconnectInFlight) return;
    if (!force && (busy || syncing || _refreshInFlight)) return;
    _reconnectInFlight = true;
    try {
      log('[HEALTH] 正在静默重连…');
      _stopMonitors();
      for (var i = 0; i < 50 && _refreshInFlight; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await _session?.close();
      final s = createSession(
        profile,
        log: log,
        onFingerprint: (fp) {
          profile.hostFingerprint = fp;
          unawaited(persist());
        },
      );
      await s.connect();
      _session = s;
      _fw = FirewallService(s);
      _ct = ConntrackService(s);
      health = HealthState.healthy;
      healthDetail = _uptimeDetail(snapshot, fallback: '重连成功');
      healthFailStreak = 0;
      lastHealthAt = DateTime.now();
      lastError = null;
      log('[HEALTH] 重连成功');
      _startMonitors();
      unawaited(refreshSnapshot(silent: true, force: true));
    } catch (e) {
      health = HealthState.down;
      healthDetail = '重连失败：$e';
      lastError = '[HEALTH] 重连失败：$e';
      log('[HEALTH] 重连失败：$e');
      _session = null;
      _fw = null;
      _ct = null;
      _lastSnapshotFp = null;
      _clearConntrack();
    } finally {
      _reconnectInFlight = false;
      _emitSession();
    }
  }

  /// 手动/按需拉取连接跟踪表（只读）。
  Future<void> refreshConntrack({bool silent = false}) async {
    if (_conntrackInFlight) return;
    if (!connected || _ct == null) {
      if (!silent && !await ensureConnected()) return;
      if (_ct == null && _session != null) _ct = ConntrackService(_session!);
      if (_ct == null) return;
    }
    _conntrackInFlight = true;
    conntrackLoading = true;
    lastConntrackError = null;
    _emitConntrack();
    try {
      final snap = await _ct!.fetch(silent: silent && !echoRemoteCommands);
      conntrack = snap;
      conntrackStats = ConntrackService.summarize(
        snap.entries,
        count: snap.count,
        max: snap.max,
      );
      if (!silent) {
        log(
          '[OK] 连接跟踪已更新（${snap.count}/${snap.max}，解析 ${snap.entries.length} 条）。',
        );
      }
    } catch (e) {
      lastConntrackError = '$e';
      if (!silent) {
        lastError = '$e';
        log('[ERR] 连接跟踪读取失败：$e');
        _emitSession();
      } else {
        log('[SYNC] 连接跟踪刷新失败：$e');
      }
    } finally {
      conntrackLoading = false;
      _conntrackInFlight = false;
      _emitConntrack();
    }
  }

  // ------------------------------------------------------------------ 操作

  /// 刷新防火墙快照。
  ///
  /// [silent] 为 true 时不写 busy、不刷日志刷屏；用于自动轮询。
  /// 不会冻结界面按钮。
  Future<void> refreshSnapshot({bool silent = false, bool force = true}) async {
    if (_refreshInFlight) return;
    // 业务操作 / 后台修改应用 / 重连中跳过自动刷新，避免与命令队列抢占
    if (silent && !force && (busy || backgroundWorking || _reconnectInFlight))
      return;
    if (!connected) {
      if (!silent) {
        if (!await ensureConnected()) return;
      } else {
        return;
      }
    }
    if (_fw == null) return;

    _refreshInFlight = true;
    syncing = true;
    var healthChanged = false;
    var needReconnect = false;
    try {
      // 自动刷新默认走轻量快照；每 N 次夹一次全量，避免型号/ARP 长期过期
      final useLight =
          silent &&
          !force &&
          snapshot != null &&
          _lightRefreshStreak < _fullRefreshEvery;
      // UI 仍 silent（不 busy / 不写 [OK]），但动态日志页要求输出命令与结果。
      final s = await _fw!.snapshot(
        light: useLight,
        silent: silent && !echoRemoteCommands,
      );
      if (useLight) {
        _lightRefreshStreak += 1;
      } else {
        _lightRefreshStreak = 0;
      }
      snapshot = _bindSnapshot(s, prev: snapshot);
      lastAutoRefreshAt = DateTime.now();
      _updateWanSpeed(snapshot!);

      // 刷新成功即视为会话健康；详情改为开机时长（不再显示「会话已建立」）
      final nextDetail = _uptimeDetail(snapshot);
      if (health != HealthState.healthy || healthFailStreak != 0) {
        health = HealthState.healthy;
        healthFailStreak = 0;
        healthDetail = nextDetail;
        healthChanged = true;
      } else if (healthDetail != nextDetail) {
        healthDetail = nextDetail;
        healthChanged = true;
      }
      lastHealthAt = DateTime.now();
      if (lastError != null && lastError!.startsWith('[HEALTH]')) {
        lastError = null;
        healthChanged = true;
      }

      final fp = _snapshotFingerprint(snapshot!);
      final contentChanged = fp != _lastSnapshotFp;
      _lastSnapshotFp = fp;

      if (!silent) {
        log('[OK] 快照已更新（${s.rules.length} 条规则）。');
      }

      // 命中差分：通知节流；内核 LOG 写入本地命中日志（含域名通道归因）
      final hitResult = contentChanged
          ? _hitMonitor.observeSamples(_enabledHitSamples(snapshot!))
          : HitObserveResult.empty;
      if (hitResult.alerts.isNotEmpty) {
        unawaited(_emitHitNotifications(hitResult.alerts));
      }
      _ingestHitPacketLogs(snapshot!, counterHits: hitResult.hits);

      // 按切片通知：计数变化只打 snapshot；健康变化只打 session
      if (contentChanged) _emitSnapshot();
      if (healthChanged) _emitSession();
      // 手动刷新且内容未变时也给一次 snapshot，让 takenAt 文案有反馈
      if (!silent && !contentChanged) _emitSnapshot();
    } catch (e) {
      if (!silent) {
        lastError = '$e';
        log('[ERR] $e');
      } else {
        log('[SYNC] 自动刷新失败：$e');
      }
      // 连续刷新失败 → 降级 / 静默重连（等本轮 finally 释放锁后再重连）
      healthFailStreak += 1;
      lastHealthAt = DateTime.now();
      healthDetail = '$e';
      if (healthFailStreak >= 2) {
        health = HealthState.down;
        lastError = '[HEALTH] $e';
        if (healthFailStreak == 2) log('[HEALTH] 连续刷新失败，尝试重连：$e');
        needReconnect = true;
      } else {
        health = HealthState.degraded;
      }
      _emitSession();
    } finally {
      _refreshInFlight = false;
      syncing = false;
      if (needReconnect) unawaited(_softReconnect());
    }
  }

  Future<void> applyTarget(BlockTarget t) async {
    if (!await ensureConnected()) return;
    // 解封后 enabled=false，点「应用封禁」应重新启用该目标。
    if (!t.enabled) {
      t.enabled = true;
      await persist();
      _emitTargets();
    }
    unawaited(
      _enqueueBackground('正在封禁 ${t.ip} …', () async {
        // 单条应用仍走全量幂等写入，保证 /etc/firewall.user 与列表一致。
        final report = await _fw!.applyAll(targets, domains: domains);
        lastReport = report;
        snapshot = report.snapshot ?? snapshot;
        if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
        log(report.toPlainText());
        _emitSnapshot();
        _emitTargets();
      }),
    );
  }

  Future<void> unblockTarget(BlockTarget t) async {
    if (!await ensureConnected()) return;
    setBusy(true, '正在解封 ${t.ip} …');
    try {
      final remaining = targets.where((e) => e.ip != t.ip).toList();
      final report = await _fw!.removeAll(
        [t],
        remaining: remaining,
        remainingDomains: domains,
      );
      lastReport = report;
      snapshot = report.snapshot ?? snapshot;
      if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
      t.enabled = false;
      await persist();
      log(report.toPlainText());
      _emitSnapshot();
      _emitTargets();
    } catch (e) {
      lastError = '$e';
      log('[ERR] $e');
    } finally {
      setBusy(false);
    }
  }

  Future<void> applyDomain(DomainBlock t) async {
    if (!await ensureConnected()) return;
    if (!t.enabled) {
      t.enabled = true;
      await persist();
      _emitTargets();
    }
    unawaited(
      _enqueueBackground('正在封禁域名 ${t.domain} …', () async {
        final report = await _fw!.reapplyDomain(
          t,
          t,
          targets: targets,
          domains: domains,
        );
        lastReport = report;
        snapshot = report.snapshot ?? snapshot;
        if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
        log(report.toPlainText());
        _emitSnapshot();
        _emitTargets();
      }),
    );
  }

  Future<void> unblockDomain(DomainBlock t) async {
    if (!await ensureConnected()) return;
    setBusy(true, '正在解封域名 ${t.domain} …');
    try {
      final remainingDomains = domains
          .where(
            (e) =>
                DomainStringRules.normalize(e.domain) !=
                DomainStringRules.normalize(t.domain),
          )
          .toList();
      final report = await _fw!.removeAll(
        const [],
        remaining: targets,
        removedDomains: [t],
        remainingDomains: remainingDomains,
      );
      lastReport = report;
      snapshot = report.snapshot ?? snapshot;
      if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
      t.enabled = false;
      await persist();
      log(report.toPlainText());
      _emitSnapshot();
      _emitTargets();
    } catch (e) {
      lastError = '$e';
      log('[ERR] $e');
    } finally {
      setBusy(false);
    }
  }

  Future<void> resyncPersistence() async {
    if (!await ensureConnected()) return;
    setBusy(true, '正在写入 /etc/firewall.user …');
    try {
      final r = await _fw!.syncPersistence(targets, domains: domains);
      lastReport = r;
      log(r.toPlainText());
      await refreshSnapshot(silent: true, force: true);
    } catch (e) {
      lastError = '$e';
      log('[ERR] $e');
    } finally {
      setBusy(false);
    }
  }

  /// 统计生效/持久化缺口（启用中的目标；含「有 DROP 无命中 LOG」）。
  ({int liveGaps, int persistGaps, int hitLogGaps}) countHealGaps(Snapshot snap) {
    final enabledIps = targets.where((t) => t.enabled);
    final enabledDomains = domains.where((t) => t.enabled);
    final dropGaps =
        enabledIps.where((t) => !snap.forwardBlocked(t.ip)).length +
        enabledDomains
            .where((t) => !DomainStringRules.fullyLive(snap, t))
            .length;
    final hitLogGaps =
        enabledIps
            .where((t) =>
                snap.forwardBlocked(t.ip) && !snap.forwardHitLogPresent(t.ip))
            .length +
        enabledDomains
            .where((t) =>
                DomainStringRules.fullyLive(snap, t) &&
                !DomainStringRules.hitLogLive(snap, t))
            .length;
    final persistGaps =
        enabledIps.where((t) => !snap.persisted(t.ip)).length +
        enabledDomains
            .where((t) => !DomainStringRules.fullyPersisted(snap, t))
            .length;
    return (
      liveGaps: dropGaps + hitLogGaps,
      persistGaps: persistGaps,
      hitLogGaps: hitLogGaps,
    );
  }

  /// 一键愈合：补齐现网 DROP / 命中 LOG 与 `/etc/firewall.user` 持久化。
  ///
  /// 只补缺失项并写文件，**不**走 `applyAll` / `firewall reload`，避免管理会话断线。
  Future<void> healAll() async {
    if (!await ensureConnected()) return;
    setBusy(true, '正在一键愈合…');
    try {
      for (var i = 0; i < 50 && _refreshInFlight; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await refreshSnapshot(silent: true, force: true);
      var snap = snapshot;
      if (snap == null) {
        log('[ERR] 无法读取路由器快照，愈合中止');
        return;
      }

      final gaps = countHealGaps(snap);
      if (gaps.liveGaps == 0 && gaps.persistGaps == 0) {
        statusMessage = '无需愈合：生效、命中 LOG 与持久化均已完整';
        log('[OK] ${statusMessage!}');
        _emitSession();
        return;
      }

      Future<OperationReport> runHeal() async {
        // 仅持久化缺口且现网（含 LOG）完整时，只写文件
        if (gaps.liveGaps == 0) {
          return _fw!.syncPersistence(targets, domains: domains);
        }
        return _fw!.healGaps(targets, domains: domains, snap: snap!);
      }

      OperationReport report;
      try {
        report = await runHeal();
      } catch (e) {
        // 写文件若仍抖动，重连再试一次
        log('[HEAL] 首次失败，尝试重连后重试：$e');
        await _softReconnect(force: true);
        if (!await ensureConnected()) rethrow;
        await refreshSnapshot(silent: true, force: true);
        snap = snapshot;
        if (snap == null) rethrow;
        report = await runHeal();
      }
      lastReport = report;
      snapshot = report.snapshot ?? snapshot;
      if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
      log(
        '[HEAL] 生效/LOG 缺失 ${gaps.liveGaps}（其中缺 LOG ${gaps.hitLogGaps}）、'
        '持久化缺失 ${gaps.persistGaps}\n${report.toPlainText()}',
      );

      await refreshSnapshot(silent: true, force: true);
      final after = snapshot == null ? gaps : countHealGaps(snapshot!);
      statusMessage =
          '愈合完成：仍缺生效/LOG ${after.liveGaps}、持久化 ${after.persistGaps}';
      if (after.liveGaps == 0 && after.persistGaps == 0) {
        statusMessage = '愈合完成：生效、命中 LOG 与持久化已对齐';
      }
      log('[HEAL] ${statusMessage!}');
      _emitSession();
      _emitSnapshot();
    } catch (e) {
      lastError = '$e';
      log('[ERR] 一键愈合失败：$e');
      unawaited(_softReconnect(force: true));
    } finally {
      setBusy(false);
    }
  }

  Future<void> reloadFirewall() async {
    if (!await ensureConnected()) return;
    setBusy(true, '正在重启防火墙并校验…');
    try {
      final r = await _fw!.reloadFirewall();
      lastReport = r;
      snapshot = r.snapshot ?? snapshot;
      if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
      log(r.toPlainText());
      _emitSnapshot();
    } catch (e) {
      lastError = '$e';
      log('[ERR] $e');
    } finally {
      setBusy(false);
    }
  }

  // ------------------------------------------------------------------ 列表维护

  Future<void> addTarget(BlockTarget t) async {
    if (targets.any((e) => e.ip == t.ip)) {
      lastError = '${t.ip} 已在列表中';
      _emitSession();
      return;
    }
    targets.add(t);
    await persist();
    _emitTargets();
    await _syncAfterListChange(reason: '新增 ${t.ip}');
  }

  /// 批量新增：一次写入本地列表，并只触发一轮自动下发。
  /// 返回新增条数；已存在的 IP 会被跳过。
  Future<int> addTargetsBatch(List<BlockTarget> items) async {
    var added = 0;
    final seen = <String>{for (final e in targets) e.ip};
    for (final t in items) {
      final ip = t.ip.trim();
      if (ip.isEmpty || seen.contains(ip)) continue;
      seen.add(ip);
      targets.add(
        BlockTarget(
          ip: ip,
          note: t.note,
          mac: t.mac,
          blockInput: false,
          enabled: t.enabled,
          createdAt: t.createdAt,
        ),
      );
      added++;
    }
    if (added == 0) {
      lastError = '没有可新增的 IP（可能均已存在）';
      _emitSession();
      return 0;
    }
    await persist();
    _emitTargets();
    await _syncAfterListChange(reason: '批量新增（+$added）');
    return added;
  }

  Future<void> updateTarget(BlockTarget old, BlockTarget next) async {
    final i = targets.indexOf(old);
    if (i >= 0) targets[i] = next;
    await persist();
    _emitTargets();
    final removed = <BlockTarget>[];
    // IP 变更：旧 IP 需先从现网卸下
    if (old.ip != next.ip) removed.add(old);
    // 从启用改为禁用：也要卸下
    if (old.enabled && !next.enabled && old.ip == next.ip) removed.add(old);
    final reason = old.ip == next.ip
        ? '更新 ${next.ip}'
        : '更新 ${old.ip} → ${next.ip}';
    // 本地已保存；路由器下发后台进行，不锁 UI
    unawaited(
      _enqueueBackground('正在自动应用：$reason', () async {
        if (!await ensureConnected()) {
          log('[AUTO] 未连接，仅保存本地；连接后请手动应用或再次修改');
          return;
        }
        await _runPendingOrImmediate(
          removed: removed,
          reason: reason,
          freezeUi: false,
        );
      }),
    );
  }

  Future<void> removeFromList(BlockTarget t) async {
    targets.remove(t);
    await persist();
    _emitTargets();
    await _syncAfterListChange(removed: [t], reason: '移除 ${t.ip}');
  }

  Future<void> addDomain(DomainBlock t) async {
    final name = DomainStringRules.normalize(t.domain);
    if (!DomainStringRules.isValidDomain(name)) {
      lastError = '域名不合法：$name';
      _emitSession();
      return;
    }
    if (domains.any((e) => DomainStringRules.normalize(e.domain) == name)) {
      lastError = '$name 已在域名列表中';
      _emitSession();
      return;
    }
    domains.add(t.copyWith(domain: name));
    await persist();
    _emitTargets();
    await _syncAfterListChange(reason: '新增域名 $name');
  }

  Future<int> addDomainsBatch(List<DomainBlock> items) async {
    var added = 0;
    final seen = <String>{
      for (final e in domains) DomainStringRules.normalize(e.domain),
    };
    for (final t in items) {
      final name = DomainStringRules.normalize(t.domain);
      if (!DomainStringRules.isValidDomain(name) || seen.contains(name))
        continue;
      seen.add(name);
      domains.add(t.copyWith(domain: name));
      added++;
    }
    if (added == 0) {
      lastError = '没有可新增的域名（可能均已存在或无效）';
      _emitSession();
      return 0;
    }
    await persist();
    _emitTargets();
    await _syncAfterListChange(reason: '批量新增域名（+$added）');
    return added;
  }

  Future<void> updateDomain(DomainBlock old, DomainBlock next) async {
    final i = domains.indexOf(old);
    if (i < 0) return;
    final normalized = DomainStringRules.normalize(next.domain);
    if (!DomainStringRules.isValidDomain(normalized)) {
      lastError = '域名不合法：$normalized';
      _emitSession();
      return;
    }
    final updated = next.copyWith(domain: normalized);
    domains[i] = updated;
    await persist();
    _emitTargets();

    // 本地已保存；改匹配方式/通道只动这一条，后台下发，不锁 UI
    if (!connected) {
      log('[AUTO] 未连接，域名已保存本地；连接后请手动应用');
      return;
    }
    unawaited(
      _enqueueBackground('正在更新域名 $normalized…', () async {
        if (!await ensureConnected()) {
          log('[AUTO] 未连接，域名已保存本地；连接后请手动应用');
          return;
        }
        final report = await _fw!.reapplyDomain(
          old,
          updated,
          targets: targets,
          domains: domains,
        );
        lastReport = report;
        snapshot = report.snapshot ?? snapshot;
        if (snapshot != null) _lastSnapshotFp = _snapshotFingerprint(snapshot!);
        log('[AUTO] 更新域名 $normalized\n${report.toPlainText()}');
        _emitSnapshot();
      }),
    );
  }

  Future<void> removeDomain(DomainBlock t) async {
    domains.remove(t);
    await persist();
    _emitTargets();
    await _syncAfterListChange(removedDomains: [t], reason: '移除域名 ${t.domain}');
  }

  // ------------------------------------------------------------------ 命中通知

  /// 启用目标下各规则维度的当前包计数（IP 源/目的、域名通道分开）。
  List<HitRuleSample> _enabledHitSamples(Snapshot snap) {
    final out = <HitRuleSample>[];
    for (final t in targets) {
      if (!t.enabled) continue;
      final note = t.note.trim();
      for (final c in snap.hitRuleCounters(t.ip)) {
        out.add(
          HitRuleSample(
            key: c.key,
            target: t.ip,
            rule: c.rule,
            packets: c.packets,
            note: note,
          ),
        );
      }
    }
    for (final t in domains) {
      if (!t.enabled) continue;
      final name = DomainStringRules.normalize(t.domain);
      if (name.isEmpty) continue;
      final note = t.note.trim();
      for (final c in DomainStringRules.hitRuleCounters(snap, t)) {
        out.add(
          HitRuleSample(
            key: c.key,
            target: name,
            rule: c.rule,
            packets: c.packets,
            note: note,
          ),
        );
      }
    }
    return out;
  }

  /// 连接成功后只建基线，不因历史命中弹通知 / 刷历史 dmesg。
  void _primeHitBaseline(Snapshot snap) {
    _hitMonitor.reset();
    _hitMonitor.observeSamples(_enabledHitSamples(snap));
    _hitPacketDeduper.reset();
    _hitPacketLogPrimed = false;
    _ingestHitPacketLogs(snap);
  }

  Future<void> _emitHitNotifications(List<HitAlert> alerts) async {
    if (alerts.isEmpty) return;
    for (final a in alerts) {
      log('[HIT] ${a.body}');
    }
    await _notifier.showHitAlerts(alerts);
  }

  /// 解析快照中的 XRF: 内核日志，写入本地命中日志（含 SRC/DST）。
  ///
  /// 域名命中按 DPT 归因到 DNS/HTTP/HTTPS；能唯一对应或本轮计数上涨时写入域名目标。
  void _ingestHitPacketLogs(
    Snapshot snap, {
    List<HitAlert> counterHits = const [],
  }) {
    final parsed = parseHitPacketLog(snap.hitLogText);
    if (!_hitPacketLogPrimed) {
      // 连接后首轮只建去重基线，避免历史 dmesg 刷屏
      _hitPacketDeduper.takeNew(parsed);
      _hitPacketLogPrimed = true;
      return;
    }
    final fresh = _hitPacketDeduper.takeNew(parsed);
    if (fresh.isEmpty) return;

    final ipNotes = <String, String>{
      for (final t in targets)
        if (t.enabled && t.note.trim().isNotEmpty) t.ip: t.note.trim(),
    };
    final enabledIps = <String>{
      for (final t in targets)
        if (t.enabled) t.ip,
    };
    final domainByChannel = <String, List<DomainBlock>>{
      'DNS': [
        for (final t in domains)
          if (t.enabled && t.blockDns) t,
      ],
      'HTTP': [
        for (final t in domains)
          if (t.enabled && t.blockHttp) t,
      ],
      'HTTPS': [
        for (final t in domains)
          if (t.enabled && t.blockHttps) t,
      ],
    };

    final rows = <HitLogEntry>[];
    for (final ev in fresh) {
      final attr = _attributeHitPacket(
        ev,
        enabledIps: enabledIps,
        ipNotes: ipNotes,
        domainByChannel: domainByChannel,
        counterHits: counterHits,
      );
      rows.add(
        HitLogEntry.fromPacket(
          event: ev,
          target: attr.target,
          rule: attr.rule,
          note: attr.note,
        ),
      );
    }
    if (rows.isEmpty) return;
    hitLogs.recordPackets(rows);
    _emitHitLogs();
    unawaited(hitLogs.save());
    // 聚合后日志可能远少于 rows；只打摘要避免运行日志也被刷爆
    final n = rows.length;
    if (n == 1) {
      log('[HIT] ${rows.first.body}');
    } else {
      log('[HIT] 本轮 ${n} 条报文命中（已写入/合并到本地命中日志）');
    }
  }

  /// 将内核 LOG 归因到封禁目标与规则标签。
  ({String target, String rule, String note}) _attributeHitPacket(
    HitPacketEvent ev, {
    required Set<String> enabledIps,
    required Map<String, String> ipNotes,
    required Map<String, List<DomainBlock>> domainByChannel,
    required List<HitAlert> counterHits,
  }) {
    if (enabledIps.contains(ev.srcIp)) {
      return (target: ev.srcIp, rule: '源', note: ipNotes[ev.srcIp] ?? '');
    }
    if (enabledIps.contains(ev.dstIp)) {
      return (target: ev.dstIp, rule: '目的', note: ipNotes[ev.dstIp] ?? '');
    }

    final channel = hitChannelFromDpt(ev.dpt);
    if (channel != null) {
      final candidates = domainByChannel[channel] ?? const <DomainBlock>[];
      DomainBlock? picked;
      if (candidates.length == 1) {
        picked = candidates.first;
      } else if (candidates.length > 1) {
        final rising = [
          for (final h in counterHits)
            if (h.rule == channel &&
                candidates.any(
                  (d) => DomainStringRules.normalize(d.domain) == h.ip,
                ))
              h,
        ]..sort((a, b) => b.delta.compareTo(a.delta));
        if (rising.isNotEmpty) {
          final name = rising.first.ip;
          for (final d in candidates) {
            if (DomainStringRules.normalize(d.domain) == name) {
              picked = d;
              break;
            }
          }
        }
      }
      if (picked != null) {
        final name = DomainStringRules.normalize(picked.domain);
        return (
          target: name.isEmpty ? picked.domain : name,
          rule: channel,
          note: picked.note.trim(),
        );
      }
      // 有通道但无法锁定域名：仍写规则标签，目标用对端 IP 便于查阅
      return (
        target: ev.dstIp.isNotEmpty ? ev.dstIp : ev.srcIp,
        rule: channel,
        note: '',
      );
    }

    return (
      target: ev.dstIp.isNotEmpty ? ev.dstIp : ev.srcIp,
      rule: '',
      note: '',
    );
  }

  // ------------------------------------------------------------------ 版本更新

  void _emitUpdate() => updateTick.bump();

  Future<void> checkForUpdate({bool silent = false}) async {
    if (checkingUpdate || downloadingUpdate) return;
    checkingUpdate = true;
    updateError = null;
    _emitUpdate();
    try {
      if (currentVersion.isEmpty) {
        final info = await PackageInfo.fromPlatform();
        currentVersion = AppUpdateService.normalizeVersion(
          info.version.isEmpty ? '0.0.0' : info.version,
        );
      }
      latestRelease = await updater.fetchLatest();
      if (!silent) {
        if (updateAvailable) {
          log('[UPD] 发现新版本 ${latestRelease!.version}（当前 $currentVersion）');
        } else {
          log('[UPD] 已是最新版本 $currentVersion');
        }
      }
    } catch (e) {
      updateError = '$e';
      if (!silent) log('[UPD] 检查更新失败：$e');
    } finally {
      checkingUpdate = false;
      _emitUpdate();
    }
  }

  /// 下载当前系统安装包并拉起安装；成功后退出本进程。
  Future<void> downloadAndApplyUpdate() async {
    if (downloadingUpdate) return;
    final release = latestRelease;
    final asset = updateAsset;
    if (release == null || asset == null) {
      throw StateError('没有适用于当前系统的安装包');
    }
    downloadingUpdate = true;
    updateReceivedBytes = 0;
    updateTotalBytes = asset.size;
    updateError = null;
    _emitUpdate();
    try {
      log('[UPD] 开始下载 ${asset.name}');
      final file = await updater.downloadAsset(
        asset,
        onProgress: (received, total) {
          updateReceivedBytes = received;
          updateTotalBytes = total;
          _emitUpdate();
        },
      );
      log('[UPD] 下载完成，正在启动安装');
      await updater.launchInstaller(file);
      await Future<void>.delayed(
        Duration(milliseconds: Platform.isMacOS ? 900 : 400),
      );
      exit(0);
    } catch (e) {
      updateError = '$e';
      log('[UPD] 更新失败：$e');
      rethrow;
    } finally {
      downloadingUpdate = false;
      _emitUpdate();
    }
  }

  // ------------------------------------------------------------------ 辅助

  void setBusy(bool v, [String? msg]) {
    final wasBusy = busy;
    busy = v;
    if (msg != null) statusMessage = msg;
    if (!v) statusMessage = null;
    _emitSession();
    // 空闲后消化排队中的自动下发
    if (wasBusy && !v && _pendingSync) {
      unawaited(_flushPendingSync());
    }
  }

  void updateProfile({
    String? host,
    int? port,
    String? username,
    String? password,
    Transport? transport,
    bool? auto,
  }) {
    profile
      ..host = host ?? profile.host
      ..port = port ?? profile.port
      ..username = username ?? profile.username
      ..password = password ?? profile.password
      ..transport = transport ?? profile.transport
      ..autoDetectGateway = auto ?? profile.autoDetectGateway;
    if (transport != null) {
      // 切换协议时给出合理的默认端口
      if (transport == Transport.ssh && profile.port == 23) profile.port = 22;
      if (transport == Transport.telnet && profile.port == 22)
        profile.port = 23;
    }
    unawaited(persist());
    _emitSession();
  }

  @override
  void dispose() {
    _stopMonitors();
    unawaited(persistForShutdown());
    _logNotifyTimer?.cancel();
    _logNotifyTimer = null;
    sessionTick.dispose();
    snapshotTick.dispose();
    targetsTick.dispose();
    logTick.dispose();
    hitLogTick.dispose();
    wanTick.dispose();
    wanUptimeTick.dispose();
    conntrackTick.dispose();
    updateTick.dispose();
    unawaited(_session?.close());
    super.dispose();
  }
}

/// 会话健康状态。
enum HealthState { unknown, healthy, degraded, down }
