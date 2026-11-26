/// 现网规则与运行日志页。
library;

import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';

class RulesPage extends StatefulWidget {
  const RulesPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  /// 当前选中的链；默认 FORWARD（封禁主要看这条）。
  String _selectedChain = 'FORWARD';

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 规则页只跟快照与会话 busy；日志页单独订 logTick
    return ListenableBuilder(
      listenable: Listenable.merge([c.snapshotTick, c.sessionTick]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final snap = c.snapshot;
    final muted = SemanticColors.muted(context);

    return Padding(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          snap == null
                              ? '尚未读取快照'
                              : '采集于 ${formatYmdHms(snap.takenAt)} · ${snap.rules.length} 条 · ${snap.host}',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: muted),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: c.busy
                            ? null
                            : () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('清空计数'),
                                    content: const Text('将执行 iptables -Z，清空 filter 表全部规则的包数与字节计数。此操作不影响封禁规则本身。'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
                                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清空')),
                                    ],
                                  ),
                                );
                                if (ok == true) await c.clearCounters();
                              },
                        icon: const Icon(Icons.restart_alt, size: 16),
                        label: const Text('清空计数'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  TabBar(
                    controller: _tabs,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    dividerColor: Colors.transparent,
                    indicatorSize: TabBarIndicatorSize.tab,
                    tabs: const [
                      Tab(text: 'iptables 规则'),
                      Tab(text: 'ARP / 接口'),
                      Tab(text: '内核信息'),
                      Tab(text: '运行日志'),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _rulesTab(context, c),
                _arpTab(context, c),
                _kernelTab(context, c),
                _logTab(context, c),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 常见链优先排序，其余按名称。
  static const _preferredChainOrder = [
    'INPUT',
    'FORWARD',
    'OUTPUT',
    'PREROUTING',
    'POSTROUTING',
  ];

  List<String> _orderedChains(List<LiveRule> rules) {
    final chains = rules.map((r) => r.chain).toSet().toList()
      ..sort((a, b) {
        final ia = _preferredChainOrder.indexOf(a);
        final ib = _preferredChainOrder.indexOf(b);
        if (ia >= 0 || ib >= 0) {
          return (ia < 0 ? 999 : ia).compareTo(ib < 0 ? 999 : ib);
        }
        return a.compareTo(b);
      });
    return chains;
  }

  Widget _rulesTab(BuildContext context, AppController c) {
    final snap = c.snapshot;
    if (snap == null) {
      return const Center(child: EmptyState(icon: Icons.table_rows_outlined, title: '暂无规则数据'));
    }
    final rows = snap.rules;
    if (rows.isEmpty) {
      return const Card(
        child: Center(child: EmptyState(icon: Icons.table_rows_outlined, title: '未解析到规则')),
      );
    }

    final chains = _orderedChains(rows);
    final selected = chains.contains(_selectedChain) ? _selectedChain : chains.first;
    if (selected != _selectedChain) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _selectedChain = selected);
      });
    }

    final chainRules = rows.where((r) => r.chain == selected).toList();
    final dropCount = chainRules.where((r) => r.target == 'DROP').length;
    final muted = SemanticColors.muted(context);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<String>(
                    segments: [
                      for (final chain in chains)
                        ButtonSegment(
                          value: chain,
                          label: Text(
                            '$chain ${rows.where((r) => r.chain == chain).length}',
                            style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
                          ),
                        ),
                    ],
                    selected: {selected},
                    onSelectionChanged: (s) => setState(() => _selectedChain = s.first),
                    showSelectedIcon: false,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      'Chain $selected',
                      style: const TextStyle(
                        fontFamily: 'Menlo',
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${chainRules.length} 条',
                      style: TextStyle(fontSize: 12, color: muted, fontWeight: FontWeight.w600),
                    ),
                    if (dropCount > 0) ...[
                      const SizedBox(width: 8),
                      StatusPill(
                        label: 'DROP $dropCount',
                        dense: true,
                        color: SemanticColors.danger(context),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: chainRules.isEmpty
                ? Center(
                    child: EmptyState(
                      icon: Icons.table_rows_outlined,
                      title: 'Chain $selected 暂无规则',
                    ),
                  )
                : SingleChildScrollView(
                    child: StretchWidth(
                      builder: (context, avail) {
                        // #/目标/源/目的/包/字节 + 边距约 520，详情列吃掉剩余宽度
                        final detailWidth =
                            flexColumnWidth(avail, reserved: 520, min: 220);
                        return DataTable(
                          headingRowHeight: 34,
                          dataRowMinHeight: 34,
                          dataRowMaxHeight: 40,
                          horizontalMargin: 8,
                          columnSpacing: 18,
                          columns: const [
                            DataColumn(label: Text('#')),
                            DataColumn(label: Text('目标')),
                            DataColumn(label: Text('源地址')),
                            DataColumn(label: Text('目的地址')),
                            DataColumn(label: Text('包数'), numeric: true),
                            DataColumn(label: Text('字节'), numeric: true),
                            DataColumn(label: Text('详情')),
                          ],
                          rows: [
                            for (final r in chainRules)
                              DataRow(
                                key: ValueKey('${r.chain}-${r.lineNumber}-${r.source}-${r.destination}-${r.target}'),
                                cells: [
                                DataCell(Text('${r.lineNumber}',
                                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12))),
                                DataCell(StatusPill(
                                  label: r.target,
                                  dense: true,
                                  color: r.target == 'DROP'
                                      ? SemanticColors.danger(context)
                                      : r.target == 'ACCEPT'
                                          ? SemanticColors.ok(context)
                                          : SemanticColors.muted(context),
                                )),
                                DataCell(Text(r.source,
                                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12))),
                                DataCell(Text(r.destination,
                                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12))),
                                DataCell(Text('${r.packets}',
                                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12))),
                                DataCell(Text('${r.bytes}',
                                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12))),
                                DataCell(SizedBox(
                                  width: detailWidth,
                                  child: Text(
                                    r.raw,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontFamily: 'Menlo',
                                      fontSize: 11.5,
                                      color: muted,
                                    ),
                                  ),
                                )),
                              ]),
                          ],
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _arpTab(BuildContext context, AppController c) {
    final snap = c.snapshot;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 减去标题区后尽量占满可用高度
        final bodyH = (constraints.maxHeight - 56).clamp(160.0, 4000.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SectionCard(
                title: 'ARP / 邻居表',
                padding: AppTokens.sectionPadding,
                child: MonoBlock(snap?.arpTable ?? '', maxHeight: bodyH),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SectionCard(
                title: '接口与地址',
                padding: AppTokens.sectionPadding,
                child: MonoBlock(snap?.interfaces ?? '', maxHeight: bodyH),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _kernelTab(BuildContext context, AppController c) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('内核与系统信息',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Expanded(child: MonoBlock(c.snapshot?.kernel ?? '', maxHeight: double.infinity)),
          ],
        ),
      ),
    );
  }

  Widget _logTab(BuildContext context, AppController c) {
    return ListenableBuilder(
      listenable: c.logTick,
      builder: (context, _) {
        final text = c.logs.join('\n');
        return LayoutBuilder(
          builder: (context, constraints) {
            final bodyH = (constraints.maxHeight - 52).clamp(160.0, 4000.0);
            return SectionCard(
              title: '运行日志',
              padding: AppTokens.sectionPadding,
              actions: [
                OutlinedButton.icon(
                  onPressed: c.clearLogs,
                  icon: const Icon(Icons.clear_all, size: 16),
                  label: const Text('清空'),
                ),
              ],
              child: SizedBox(
                height: bodyH,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SingleChildScrollView(
                    reverse: true,
                    child: MonoBlock(
                      text.isEmpty ? '（暂无日志）' : text,
                      maxHeight: double.infinity,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
