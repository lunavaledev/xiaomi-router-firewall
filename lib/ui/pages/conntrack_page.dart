/// 实时连接页：只读展示 /proc/net/nf_conntrack。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum _NetScope {
  all,
  /// 原始方向两端都是私网。
  lan,
  /// 私网 → 公网。
  toPublic,
  /// 公网 → 私网。
  fromPublic,
}

extension on _NetScope {
  String get label => switch (this) {
        _NetScope.all => '全部网段',
        _NetScope.lan => '局域网',
        _NetScope.toPublic => '出网',
        _NetScope.fromPublic => '来自公网',
      };
}

String _stateLabel(ConntrackEntry e) {
  if (e.state.isNotEmpty) return e.state;
  if (e.unreplied) return 'UNREPLIED';
  if (e.assured) return 'ASSURED';
  return '—';
}

bool _isPrivateIp(String ip) {
  final t = ip.trim().toLowerCase();
  if (t.isEmpty) return false;
  if (t.contains(':')) {
    // IPv6：本机 / 链路本地 / ULA
    if (t == '::1') return true;
    if (t.startsWith('fe80:')) return true;
    if (t.startsWith('fc') || t.startsWith('fd')) return true;
    return false;
  }
  final parts = t.split('.');
  if (parts.length != 4) return false;
  final a = int.tryParse(parts[0]);
  final b = int.tryParse(parts[1]);
  if (a == null || b == null) return false;
  if (a == 10) return true;
  if (a == 127) return true;
  if (a == 192 && b == 168) return true;
  if (a == 169 && b == 254) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  return false;
}

bool _matchScope(ConntrackEntry e, _NetScope scope) {
  if (scope == _NetScope.all) return true;
  final srcPriv = _isPrivateIp(e.src);
  final dstPriv = _isPrivateIp(e.dst);
  return switch (scope) {
    _NetScope.all => true,
    _NetScope.lan => srcPriv && dstPriv,
    _NetScope.toPublic => srcPriv && !dstPriv,
    _NetScope.fromPublic => !srcPriv && dstPriv,
  };
}

class ConntrackPage extends StatefulWidget {
  const ConntrackPage({
    super.key,
    required this.controller,
    this.active = false,
  });

  final AppController controller;

  /// 侧栏当前是否选中本页（IndexedStack 保活时用于进入时刷新）。
  final bool active;

  @override
  State<ConntrackPage> createState() => _ConntrackPageState();
}

class _ConntrackPageState extends State<ConntrackPage> {
  final TextEditingController _filterCtrl = TextEditingController();
  Timer? _pollTimer;

  /// null = 全部协议。
  String? _proto;

  /// null = 全部状态。
  String? _state;

  _NetScope _scope = _NetScope.all;

  AppController get c => widget.controller;

  bool get _hasFilter =>
      _proto != null ||
      _state != null ||
      _scope != _NetScope.all ||
      _filterCtrl.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _filterCtrl.addListener(() => setState(() {}));
    if (widget.active) {
      unawaited(_ensureLoaded());
    }
    _syncPollTimer();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _filterCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ConntrackPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      if (widget.active) unawaited(_ensureLoaded());
      _syncPollTimer();
    }
  }

  Future<void> _ensureLoaded() async {
    if (!c.connected) return;
    if (c.conntrack == null && !c.conntrackLoading) {
      await c.refreshConntrack(silent: true);
    }
  }

  void _syncPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!widget.active) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted || !widget.active || !c.connected || !c.uiAttentive) return;
      unawaited(c.refreshConntrack(silent: true));
    });
  }

  void _clearFilters() {
    setState(() {
      _proto = null;
      _state = null;
      _scope = _NetScope.all;
      _filterCtrl.clear();
    });
  }

  void _setKeyword(String value) {
    _filterCtrl.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  String _formatBytes(int n) {
    final v = n < 0 ? 0 : n;
    if (v < 1000) return '$v B';
    if (v < 1000 * 1000) return '${(v / 1000).toStringAsFixed(1)} KB';
    if (v < 1000 * 1000 * 1000) return '${(v / (1000 * 1000)).toStringAsFixed(2)} MB';
    return '${(v / (1000 * 1000 * 1000)).toStringAsFixed(2)} GB';
  }

  bool _matchProto(ConntrackEntry e) {
    if (_proto == null) return true;
    if (_proto == 'icmp') return e.protocol == 'icmp' || e.protocol == 'icmpv6';
    return e.protocol == _proto;
  }

  bool _matchState(ConntrackEntry e) {
    if (_state == null) return true;
    return _stateLabel(e) == _state;
  }

  List<ConntrackEntry> _filtered(List<ConntrackEntry> all) {
    final q = _filterCtrl.text.trim().toLowerCase();
    return [
      for (final e in all)
        if (_matchProto(e) &&
            _matchState(e) &&
            _matchScope(e, _scope) &&
            (q.isEmpty ||
                e.src.toLowerCase().contains(q) ||
                e.dst.toLowerCase().contains(q) ||
                e.replySrc.toLowerCase().contains(q) ||
                e.replyDst.toLowerCase().contains(q) ||
                e.state.toLowerCase().contains(q) ||
                e.protocol.contains(q) ||
                '${e.sport}'.contains(q) ||
                '${e.dport}'.contains(q) ||
                e.endpointLabel.toLowerCase().contains(q)))
          e,
    ];
  }

  int _countProto(List<ConntrackEntry> all, String? proto) {
    if (proto == null) return all.length;
    return all.where((e) {
      if (proto == 'icmp') return e.protocol == 'icmp' || e.protocol == 'icmpv6';
      return e.protocol == proto;
    }).length;
  }

  int _countScope(List<ConntrackEntry> all, _NetScope scope) =>
      all.where((e) => _matchScope(e, scope)).length;

  List<MapEntry<String, int>> _stateCounts(List<ConntrackEntry> all) {
    final m = <String, int>{};
    for (final e in all) {
      final k = _stateLabel(e);
      m[k] = (m[k] ?? 0) + 1;
    }
    const preferred = [
      'ESTABLISHED',
      'UNREPLIED',
      'ASSURED',
      'TIME_WAIT',
      'SYN_SENT',
      'SYN_RECV',
      'CLOSE_WAIT',
      'FIN_WAIT',
      'FIN_WAIT2',
      'LAST_ACK',
      'CLOSE',
      'LISTEN',
    ];
    final list = m.entries.toList()
      ..sort((a, b) {
        final ia = preferred.indexOf(a.key);
        final ib = preferred.indexOf(b.key);
        if (ia >= 0 || ib >= 0) {
          return (ia < 0 ? 999 : ia).compareTo(ib < 0 ? 999 : ib);
        }
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.compareTo(b.key);
      });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        c.sessionTick,
        c.conntrackTick,
      ]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final snap = c.conntrack;
    final stats = c.conntrackStats;
    final entries = snap?.entries ?? const <ConntrackEntry>[];
    final filtered = _filtered(entries);
    final stateCounts = _stateCounts(entries);

    return Padding(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: '连接跟踪',
            subtitle: !c.connected
                ? '未连接'
                : c.conntrackLoading && snap == null
                    ? '读取中…'
                    : (snap == null
                        ? '尚未拉取'
                        : '${formatYmdHms(snap.takenAt)} · ${snap.count}/${snap.max}'),
            actions: [
              if (c.connected)
                OutlinedButton.icon(
                  onPressed: c.conntrackLoading
                      ? null
                      : () => unawaited(c.refreshConntrack()),
                  icon: c.conntrackLoading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh, size: 16),
                  label: Text(c.conntrackLoading ? '刷新中' : '刷新'),
                ),
            ],
            child: !c.connected
                ? const EmptyState(
                    icon: Icons.hub_outlined,
                    title: '尚未连接路由器',
                    hint: '连接路由器后显示实时连接表（只读）。',
                  )
                : stats == null
                    ? EmptyState(
                        icon: Icons.hub_outlined,
                        title: c.conntrackLoading ? '正在读取连接表…' : '暂无连接数据',
                        hint: c.lastConntrackError ??
                            (c.conntrackLoading ? null : '点击刷新拉取 /proc/net/nf_conntrack。'),
                        action: c.conntrackLoading
                            ? null
                            : FilledButton.tonalIcon(
                                onPressed: () => unawaited(c.refreshConntrack()),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('立即拉取'),
                              ),
                      )
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          StatusPill(
                            label: '${stats.total} / ${stats.max}',
                            color: stats.usageRatio > 0.8
                                ? SemanticColors.warn(context)
                                : SemanticColors.info(context),
                            icon: Icons.table_rows_outlined,
                          ),
                          StatusPill(
                            label: 'TCP ${stats.tcp}',
                            color: SemanticColors.ok(context),
                          ),
                          StatusPill(
                            label: 'UDP ${stats.udp}',
                            color: SemanticColors.info(context),
                          ),
                          StatusPill(
                            label: 'ICMP ${stats.icmp}',
                            color: SemanticColors.muted(context),
                          ),
                          if (stats.other > 0)
                            StatusPill(
                              label: '其他 ${stats.other}',
                              color: SemanticColors.muted(context),
                            ),
                          StatusPill(
                            label: 'IPv4 ${stats.ipv4}',
                            color: SemanticColors.info(context),
                            dense: true,
                          ),
                          if (stats.ipv6 > 0)
                            StatusPill(
                              label: 'IPv6 ${stats.ipv6}',
                              color: SemanticColors.info(context),
                              dense: true,
                            ),
                          StatusPill(
                            label: '局域网 ${_countScope(entries, _NetScope.lan)}',
                            color: SemanticColors.ok(context),
                            dense: true,
                          ),
                          StatusPill(
                            label: '出网 ${_countScope(entries, _NetScope.toPublic)}',
                            color: SemanticColors.info(context),
                            dense: true,
                          ),
                        ],
                      ),
          ),
          if (stats != null && stats.topSources.isNotEmpty) ...[
            const SizedBox(height: 10),
            SectionCard(
              title: '热点摘要',
              subtitle: '点击条目可快筛到列表',
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 720;
                  final src = _TopList(
                    title: 'Top 源地址',
                    items: stats.topSources,
                    onTap: (ip) => setState(() => _setKeyword(ip)),
                  );
                  final dst = _TopList(
                    title: 'Top 目的地址',
                    items: stats.topDestinations,
                    onTap: (ip) => setState(() => _setKeyword(ip)),
                  );
                  final st = _TopList(
                    title: '状态分布',
                    items: stats.byState,
                    onTap: (name) => setState(() => _state = name),
                  );
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: src),
                        const SizedBox(width: 12),
                        Expanded(child: dst),
                        const SizedBox(width: 12),
                        Expanded(child: st),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      src,
                      const SizedBox(height: 10),
                      dst,
                      const SizedBox(height: 10),
                      st,
                    ],
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: SectionCard(
              title: '连接列表',
              expand: true,
              padding: AppTokens.sectionPadding,
              actions: [
                if (snap != null)
                  Text(
                    _hasFilter
                        ? '筛选 ${filtered.length}/${entries.length}'
                        : '全部 ${entries.length}',
                    style: TextStyle(fontSize: 12, color: muted, fontWeight: FontWeight.w600),
                  ),
                if (_hasFilter) ...[
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _clearFilters,
                    child: const Text('清除筛选'),
                  ),
                ],
              ],
              child: !c.connected
                  ? const Center(
                      child: EmptyState(
                        icon: Icons.hub_outlined,
                        title: '暂无连接数据',
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _FilterChip(
                                label: '全部 ${_countProto(entries, null)}',
                                selected: _proto == null,
                                onSelected: () => setState(() => _proto = null),
                              ),
                              const SizedBox(width: 6),
                              for (final p in const ['tcp', 'udp', 'icmp']) ...[
                                _FilterChip(
                                  label: '${p.toUpperCase()} ${_countProto(entries, p)}',
                                  selected: _proto == p,
                                  onSelected: () => setState(() => _proto = p),
                                ),
                                const SizedBox(width: 6),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final s in _NetScope.values) ...[
                                _FilterChip(
                                  label: '${s.label} ${_countScope(entries, s)}',
                                  selected: _scope == s,
                                  onSelected: () => setState(() => _scope = s),
                                ),
                                const SizedBox(width: 6),
                              ],
                            ],
                          ),
                        ),
                        if (stateCounts.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                _FilterChip(
                                  label: '全部状态',
                                  selected: _state == null,
                                  onSelected: () => setState(() => _state = null),
                                ),
                                const SizedBox(width: 6),
                                for (final e in stateCounts.take(10)) ...[
                                  _FilterChip(
                                    label: '${e.key} ${e.value}',
                                    selected: _state == e.key,
                                    onSelected: () => setState(() => _state = e.key),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        TextField(
                          controller: _filterCtrl,
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: '按 IP / 端口 / 状态筛选',
                            prefixIcon: const Icon(Icons.search, size: 18),
                            suffixIcon: _filterCtrl.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清除',
                                    onPressed: () {
                                      _filterCtrl.clear();
                                      setState(() {});
                                    },
                                    icon: const Icon(Icons.close, size: 16),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: snap == null
                              ? Center(
                                  child: Text(
                                    c.conntrackLoading ? '读取中…' : '点击上方刷新拉取连接表',
                                    style: TextStyle(color: muted, fontSize: 13),
                                  ),
                                )
                              : filtered.isEmpty
                                  ? Center(
                                      child: EmptyState(
                                        icon: Icons.filter_alt_off_outlined,
                                        title: '没有匹配的连接',
                                        hint: '换个筛选条件试试。',
                                        action: TextButton(
                                          onPressed: _clearFilters,
                                          child: const Text('清除筛选'),
                                        ),
                                      ),
                                    )
                                  : _ConnTable(
                                      entries: filtered,
                                      formatBytes: _formatBytes,
                                    ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final border = SemanticColors.border(context);
    return ChoiceChip(
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: selected ? Colors.white : scheme.onSurface,
        ),
      ),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      side: BorderSide(color: selected ? scheme.primary : border),
      selectedColor: scheme.primary,
      onSelected: (_) => onSelected(),
    );
  }
}

class _TopList extends StatelessWidget {
  const _TopList({
    required this.title,
    required this.items,
    this.onTap,
  });

  final String title;
  final List<MapEntry<String, int>> items;
  final ValueChanged<String>? onTap;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: muted),
        ),
        const SizedBox(height: 6),
        for (final e in items.take(5))
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              onTap: onTap == null ? null : () => onTap!(e.key),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        e.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Menlo',
                          fontFamilyFallback: const [
                            'Consolas',
                            'DejaVu Sans Mono',
                            'Courier New',
                          ],
                          fontSize: 12,
                          height: 1.3,
                          color: onTap == null ? null : scheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${e.value}',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ConnTable extends StatelessWidget {
  const _ConnTable({
    required this.entries,
    required this.formatBytes,
  });

  final List<ConntrackEntry> entries;
  final String Function(int) formatBytes;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    // 连接表可能很大，限制展示行数，避免 DataTable 卡顿。
    const maxRows = 400;
    final shown = entries.length > maxRows ? entries.take(maxRows).toList() : entries;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (entries.length > maxRows)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '仅显示前 $maxRows 条（共 ${entries.length}）。可用筛选缩小范围。',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            child: StretchWidth(
              builder: (context, avail) {
                final endW = flexColumnWidth(avail, reserved: 420, min: 220, max: 520);
                return DataTable(
                  headingRowHeight: 36,
                  dataRowMinHeight: 34,
                  dataRowMaxHeight: 44,
                  columnSpacing: 16,
                  horizontalMargin: 8,
                  columns: [
                    DataColumn(label: Text('协议', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
                    DataColumn(label: Text('状态', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
                    DataColumn(label: Text('方向', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
                    DataColumn(label: Text('包', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
                    DataColumn(label: Text('流量', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
                    DataColumn(label: Text('TTL', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
                  ],
                  rows: [
                    for (final e in shown)
                      DataRow(
                        cells: [
                          DataCell(_Mono(e.protocol.toUpperCase())),
                          DataCell(_StateCell(e)),
                          DataCell(_Mono(e.endpointLabel, width: endW)),
                          DataCell(_Mono('${e.packetsTotal}')),
                          DataCell(_Mono(formatBytes(e.bytesTotal))),
                          DataCell(_Mono('${e.timeout}')),
                        ],
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _StateCell extends StatelessWidget {
  const _StateCell(this.e);

  final ConntrackEntry e;

  @override
  Widget build(BuildContext context) {
    final label = _stateLabel(e);
    final color = switch (label) {
      'ESTABLISHED' => SemanticColors.ok(context),
      'TIME_WAIT' || 'CLOSE' || 'CLOSE_WAIT' || 'FIN_WAIT' || 'FIN_WAIT2' || 'LAST_ACK' =>
        SemanticColors.warn(context),
      'UNREPLIED' => SemanticColors.muted(context),
      _ => SemanticColors.info(context),
    };
    return StatusPill(label: label, color: color, dense: true);
  }
}

class _Mono extends StatelessWidget {
  const _Mono(this.text, {this.width});

  final String text;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final child = Text(
      text,
      style: const TextStyle(
        fontFamily: 'Menlo',
        fontFamilyFallback: ['Consolas', 'DejaVu Sans Mono', 'Courier New'],
        fontSize: 12,
        height: 1.3,
      ),
    );
    if (width == null) return child;
    return SizedBox(width: width, child: child);
  }
}
