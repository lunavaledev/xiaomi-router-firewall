/// 公网健康页：近 24h 网速曲线（断网红色竖带）与探测状态。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../../services/wan_public_ip_history.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/wan_uptime_chart.dart';

/// IndexedStack 保活时，非当前页不订阅高频 tick，避免后台无意义重绘。
final ChangeNotifier _wanHealthIdle = ChangeNotifier();

class WanHealthPage extends StatefulWidget {
  const WanHealthPage({
    super.key,
    required this.controller,
    this.active = false,
  });

  final AppController controller;
  final bool active;

  @override
  State<WanHealthPage> createState() => _WanHealthPageState();
}

class _WanHealthPageState extends State<WanHealthPage> {
  static const _ranges = <({String label, Duration window})>[
    (label: '15分', window: Duration(minutes: 15)),
    (label: '1小时', window: Duration(hours: 1)),
    (label: '3小时', window: Duration(hours: 3)),
    (label: '6小时', window: Duration(hours: 6)),
    (label: '12小时', window: Duration(hours: 12)),
    (label: '24小时', window: Duration(hours: 24)),
  ];

  Duration _window = const Duration(hours: 1);

  @override
  void didUpdateWidget(covariant WanHealthPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: widget.active
          ? Listenable.merge([c.sessionTick, c.wanTick, c.wanUptimeTick])
          : _wanHealthIdle,
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = widget.controller;
    final window = _window;
    final summary = c.wanUptime.summary(window: window);
    final samples = c.wanUptime.recentSamples(window: window);
    final outages = c.wanUptime.outages(window: window);
    final ipChanges = c.wanPublicIpHistory.recentChanges(limit: 8);
    final onlineNow = c.lastPublicOnline;

    return SingleChildScrollView(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: '当前状态',
            subtitle: c.connected ? '连通约 5 秒 · IP 约 60 秒' : null,
            child: !c.connected
                ? const EmptyState(
                    icon: Icons.public_off_outlined,
                    title: '尚未连接路由器',
                    hint: '连接路由器后显示。',
                  )
                : _StatusStrip(
                    online: onlineNow,
                    publicIp: _publicIpLine(c),
                    publicIpCopyable: c.publicIp.trim().isNotEmpty,
                    wanLine: _wanIpLine(c),
                  ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            title: '最近 ${_rangeTitle(window)}网速',
            subtitle: _uptimeSubtitle(c, summary),
            actions: [
              for (final r in _ranges)
                _RangeChip(
                  label: r.label,
                  selected: r.window == window,
                  onSelected: () {
                    if (_window == r.window) return;
                    setState(() => _window = r.window);
                  },
                ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (summary.sampledCount > 0) ...[
                  _StatChips(
                    ratio: summary.ratio,
                    coverageRatio: summary.coverageRatio,
                    outageCount: outages.length,
                    longestOutage: _longestOutage(outages),
                    sampledMinutes: summary.sampledMinutes,
                  ),
                  const SizedBox(height: 12),
                ],
                WanUptimeChart(
                  samples: samples,
                  window: window,
                  active: widget.active,
                  height: 148,
                ),
                if (outages.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _OutageList(outages: outages.take(5).toList()),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          SectionCard(
            title: '公网 IP 变化',
            subtitle: c.connected ? null : '未连接',
            child: ipChanges.isEmpty
                ? EmptyState(
                    icon: Icons.swap_horiz_outlined,
                    title: c.connected ? '暂无 IP 变化' : '尚未连接路由器',
                    hint: c.connected ? '首次探测到公网 IP 或地址变更后会出现记录。' : '连接路由器后显示。',
                  )
                : _PublicIpChangeList(events: ipChanges),
          ),
        ],
      ),
    );
  }

  Duration? _longestOutage(
    List<({DateTime start, DateTime end, int samples})> outages,
  ) {
    if (outages.isEmpty) return null;
    var best = Duration.zero;
    for (final o in outages) {
      final d = o.end.difference(o.start);
      if (d > best) best = d;
    }
    // 单点掉线：用探测间隔近似。
    if (best == Duration.zero) return const Duration(seconds: 5);
    return best;
  }

  String _rangeTitle(Duration window) {
    if (window.inMinutes < 60) return '${window.inMinutes} 分钟';
    return '${window.inHours} 小时';
  }

  String _uptimeSubtitle(
    AppController c,
    ({
      int onlineMinutes,
      int sampledMinutes,
      int onlineSamples,
      int sampledCount,
      double ratio,
      double coverageRatio,
    })
    s,
  ) {
    if (s.sampledCount <= 0) {
      return c.connected ? '采样中…' : '未连接';
    }
    final onlineH = s.onlineMinutes ~/ 60;
    final onlineM = s.onlineMinutes % 60;
    return '所选时段在线约 $onlineH小时$onlineM分';
  }

  String _wanIpLine(AppController c) {
    final ip = c.wanIp.trim();
    if (ip.isEmpty) return '未能读取 WAN IP';
    final iface = c.wanIface.trim();
    return iface.isEmpty ? ip : '$ip（$iface）';
  }

  String _publicIpLine(AppController c) {
    final ip = c.publicIp.trim();
    if (ip.isEmpty) {
      return c.lastPublicOnline == false ? '无网，暂不可探测' : '正在探测…';
    }
    return ip;
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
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

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({
    required this.online,
    required this.publicIp,
    required this.publicIpCopyable,
    required this.wanLine,
  });

  final bool? online;
  final String publicIp;
  final bool publicIpCopyable;
  final String wanLine;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final onlineLabel = online == null ? '探测中' : (online! ? '有网' : '无网');
    final onlineColor = online == null
        ? SemanticColors.info(context)
        : (online!
              ? SemanticColors.ok(context)
              : SemanticColors.danger(context));

    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        StatusPill(
          dense: true,
          icon: online == true
              ? Icons.cloud_done_outlined
              : (online == false
                    ? Icons.cloud_off_outlined
                    : Icons.cloud_sync_outlined),
          label: onlineLabel,
          color: onlineColor,
        ),
        _InlineFact(
          label: '公网',
          value: publicIp,
          mono: true,
          copyable: publicIpCopyable,
          muted: muted,
        ),
        _InlineFact(
          label: 'WAN',
          value: wanLine,
          mono: true,
          copyable: wanLine.trim().isNotEmpty && !wanLine.startsWith('未能'),
          muted: muted,
        ),
      ],
    );
  }
}

class _InlineFact extends StatelessWidget {
  const _InlineFact({
    required this.label,
    required this.value,
    required this.muted,
    this.mono = false,
    this.copyable = false,
  });

  final String label;
  final String value;
  final Color muted;
  final bool mono;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: muted)),
        const SizedBox(width: 6),
        SelectableText(
          value,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.2,
            fontFamily: mono ? 'Menlo' : null,
            fontFamilyFallback: mono ? const ['Consolas', 'Courier New'] : null,
          ),
        ),
        if (copyable)
          IconButton(
            tooltip: '复制',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: value.trim()));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('已复制$label')));
            },
            icon: const Icon(Icons.copy_outlined, size: 14),
          ),
      ],
    );
  }
}

class _StatChips extends StatelessWidget {
  const _StatChips({
    required this.ratio,
    required this.coverageRatio,
    required this.outageCount,
    required this.longestOutage,
    required this.sampledMinutes,
  });

  final double ratio;
  final double coverageRatio;
  final int outageCount;
  final Duration? longestOutage;
  final int sampledMinutes;

  @override
  Widget build(BuildContext context) {
    final sampledH = sampledMinutes ~/ 60;
    final sampledM = sampledMinutes % 60;
    final coverPct = (coverageRatio * 100).toStringAsFixed(0);
    final longest = longestOutage == null ? '—' : _fmtDuration(longestOutage!);
    final sampledLabel = sampledH > 0 ? '$sampledH小时$sampledM分' : '$sampledM分';
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _Chip(
          label: '在线率',
          value: '${(ratio * 100).toStringAsFixed(0)}%',
          emphasize: ratio < 0.99,
        ),
        _Chip(
          label: '掉线',
          value: outageCount == 0 ? '无' : '$outageCount 次',
          emphasize: outageCount > 0,
          danger: outageCount > 0,
        ),
        _Chip(label: '最长中断', value: longest, emphasize: outageCount > 0),
        _Chip(
          label: '有数据',
          value: '$sampledLabel · $coverPct%',
          emphasize: coverageRatio < 0.99,
        ),
      ],
    );
  }

  static String _fmtDuration(Duration d) {
    if (d.inHours > 0) {
      final m = d.inMinutes % 60;
      return m > 0 ? '${d.inHours}小时$m分' : '${d.inHours}小时';
    }
    if (d.inMinutes > 0) {
      final s = d.inSeconds % 60;
      return s > 0 ? '${d.inMinutes}分$s秒' : '${d.inMinutes}分';
    }
    return '${d.inSeconds}秒';
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.danger = false,
  });

  final String label;
  final String value;
  final bool emphasize;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final border = SemanticColors.border(context);
    final valueColor = danger
        ? SemanticColors.danger(context)
        : (emphasize
              ? Theme.of(context).colorScheme.onSurface
              : Theme.of(context).colorScheme.onSurface);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: SemanticColors.surfaceMuted(context),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 11.5, color: muted)),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _PublicIpChangeList extends StatelessWidget {
  const _PublicIpChangeList({required this.events});

  final List<WanPublicIpEvent> events;

  static const _mono = TextStyle(
    fontFamily: 'Menlo',
    fontFamilyFallback: ['Consolas', 'DejaVu Sans Mono', 'Courier New'],
    fontSize: 12.5,
  );

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);

    return StretchWidth(
      builder: (context, avail) {
        final noteWidth =
            flexColumnWidth(avail, reserved: 420, min: 80, max: 400);
        return DataTable(
          headingRowHeight: 28,
          dataRowMinHeight: 28,
          dataRowMaxHeight: 30,
          horizontalMargin: 8,
          columnSpacing: 22,
          columns: const [
            DataColumn(label: Text('时间')),
            DataColumn(label: Text('公网 IP')),
            DataColumn(label: Text('原地址')),
            DataColumn(label: Text('说明')),
          ],
          rows: [
            for (final e in events)
              DataRow(
                cells: [
                  DataCell(Text(
                    _ymdHm(e.at),
                    style: TextStyle(
                      fontSize: 12,
                      color: muted,
                      fontFamily: 'Menlo',
                    ),
                  )),
                  DataCell(SelectableText(e.ip, style: _mono)),
                  DataCell(Text(
                    e.previousIp.isEmpty ? '—' : e.previousIp,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontFamily: 'Menlo',
                      color: e.previousIp.isEmpty ? muted : null,
                    ),
                  )),
                  DataCell(SizedBox(
                    width: noteWidth,
                    child: Text(
                      e.previousIp.isEmpty ? '首次记录' : '地址变更',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  )),
                ],
              ),
          ],
        );
      },
    );
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _ymdHm(DateTime t) =>
      '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} ${_hm(t)}';
}

class _OutageList extends StatelessWidget {
  const _OutageList({required this.outages});

  final List<({DateTime start, DateTime end, int samples})> outages;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    // 列表按时间倒序，最近掉线在上。
    final items = [...outages]..sort((a, b) => b.start.compareTo(a.start));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '最近掉线',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: muted,
          ),
        ),
        const SizedBox(height: 6),
        StretchWidth(
          builder: (context, avail) {
            return DataTable(
              headingRowHeight: 28,
              dataRowMinHeight: 28,
              dataRowMaxHeight: 30,
              horizontalMargin: 8,
              columnSpacing: 22,
              columns: const [
                DataColumn(label: Text('开始')),
                DataColumn(label: Text('结束')),
                DataColumn(label: Text('时长')),
                DataColumn(label: Text('采样'), numeric: true),
              ],
              rows: [
                for (final o in items)
                  DataRow(
                    cells: [
                      DataCell(Text(
                        _ymdHm(o.start),
                        style: TextStyle(
                          fontSize: 12,
                          fontFamily: 'Menlo',
                        ),
                      )),
                      DataCell(Text(
                        _ymdHm(o.end),
                        style: const TextStyle(
                          fontSize: 12,
                          fontFamily: 'Menlo',
                        ),
                      )),
                      DataCell(Text(
                        _fmt(o.start, o.end),
                        style: TextStyle(fontSize: 12, color: muted),
                      )),
                      DataCell(Text(
                        '${o.samples}',
                        style: TextStyle(fontSize: 12, color: muted),
                      )),
                    ],
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _ymdHm(DateTime t) =>
      '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} ${_hm(t)}';

  static String _fmt(DateTime a, DateTime b) {
    final d = b.difference(a);
    if (d.inMinutes <= 0 && d.inSeconds < 30) return '约数秒';
    if (d.inHours > 0) {
      final m = d.inMinutes % 60;
      return m > 0 ? '${d.inHours}小时$m分' : '${d.inHours}小时';
    }
    if (d.inMinutes > 0) return '${d.inMinutes}分';
    return '${d.inSeconds}秒';
  }
}
