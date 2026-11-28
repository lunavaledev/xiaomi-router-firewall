/// 现网规则页。
library;

import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../../services/iptables_rule_edit.dart';
import '../theme.dart';
import '../widgets/common.dart';

class RulesPage extends StatefulWidget {
  const RulesPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  /// 当前选中的链；默认 FORWARD（封禁主要看这条）。
  String _selectedChain = 'FORWARD';

  /// 跳到引用规则后高亮该行。
  int? _highlightLine;

  AppController get c => widget.controller;

  void _selectChain(String chain, {int? highlightLine}) {
    setState(() {
      _selectedChain = chain;
      _highlightLine = highlightLine;
    });
  }

  /// 从目标列跳进子链；可再靠「被引用」连续往上追。
  void _jumpIntoTarget(LiveRule from) {
    _selectChain(from.target);
  }

  /// 跳到某一处引用；到新链后菜单换成该链的引用，可继续往上追。
  void _jumpToReferrer(_ChainNavPoint referrer) {
    _selectChain(referrer.chain, highlightLine: referrer.lineNumber);
  }

  List<_ChainNavPoint> _referrerPoints(List<LiveRule> live) => [
        for (final r in live)
          _ChainNavPoint(chain: r.chain, lineNumber: r.lineNumber, packets: r.packets),
      ];

  @override
  Widget build(BuildContext context) {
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
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      snap == null
                          ? '尚未加载规则'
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
                                content: const Text('将清空当前命中计数，不影响已有封禁规则。'),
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
            ),
          ),
          const SizedBox(height: 10),
          Expanded(child: _rulesTab(context, c)),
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

  /// 有规则的链 + 被跳转引用的链（含空链，如 macfilter_wan）。
  List<String> _orderedChains(Snapshot snap) {
    final known = snap.chains.toSet();
    final names = <String>{
      ...snap.rules.map((r) => r.chain),
      // 目标列可跳转的空链也要进 chip，否则点进后会被重置
      ...snap.rules.map((r) => r.target).where(known.contains),
    };
    if (names.isEmpty && known.isNotEmpty) names.addAll(known);
    if (known.contains(_selectedChain)) names.add(_selectedChain);
    final chains = names.toList()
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
    final chains = _orderedChains(snap);
    if (rows.isEmpty && chains.isEmpty) {
      return const Card(
        child: Center(child: EmptyState(icon: Icons.table_rows_outlined, title: '未解析到规则')),
      );
    }

    final selected = chains.contains(_selectedChain)
        ? _selectedChain
        : (chains.isNotEmpty ? chains.first : _selectedChain);
    if (selected != _selectedChain) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _selectedChain = selected);
      });
    }

    final chainRules = rows.where((r) => r.chain == selected).toList();
    final dropCount = chainRules.where((r) => r.target == 'DROP').length;
    // 其他链里目标指向当前链的规则 = 可继续往上追的引用位置
    final referrerMenuItems = _referrerPoints(
      rows.where((r) => r.target == selected && r.chain != selected).toList(),
    );
    final muted = SemanticColors.muted(context);
    final scheme = Theme.of(context).colorScheme;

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
                  child: _ChainChips(
                    chains: chains,
                    selected: selected,
                    countOf: (chain) => rows.where((r) => r.chain == chain).length,
                    onSelected: _selectChain,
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
                    if (referrerMenuItems.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      _ReferrerMenu(
                        items: referrerMenuItems,
                        onJump: _jumpToReferrer,
                      ),
                    ],
                    const Spacer(),
                    FilledButton.tonalIcon(
                      onPressed: c.connected && !c.busy
                          ? () => _addRule(selected)
                          : null,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('新增规则'),
                    ),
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
                        // #/目标/源/目的/包/字节/操作 + 边距约 600，详情列吃掉剩余宽度
                        final detailWidth =
                            flexColumnWidth(avail, reserved: 600, min: 180);
                        final canEdit = c.connected && !c.busy;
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
                            DataColumn(label: Text('操作')),
                          ],
                          rows: [
                            for (final r in chainRules)
                              DataRow(
                                key: ValueKey('${r.chain}-${r.lineNumber}-${r.source}-${r.destination}-${r.target}'),
                                selected: _highlightLine == r.lineNumber,
                                color: _highlightLine == r.lineNumber
                                    ? WidgetStatePropertyAll(
                                        scheme.primaryContainer.withValues(alpha: 0.55),
                                      )
                                    : null,
                                cells: [
                                DataCell(Text('${r.lineNumber}',
                                    style: const TextStyle(fontFamily: 'Menlo', fontSize: 12))),
                                DataCell(
                                  _TargetCell(
                                    target: r.target,
                                    isChainJump: chains.contains(r.target),
                                  ),
                                  onTap: chains.contains(r.target)
                                      ? () => _jumpIntoTarget(r)
                                      : null,
                                ),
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
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: '编辑',
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 18,
                                        onPressed: canEdit ? () => _editRule(r) : null,
                                        icon: const Icon(Icons.edit_outlined),
                                      ),
                                      IconButton(
                                        tooltip: '删除',
                                        visualDensity: VisualDensity.compact,
                                        iconSize: 18,
                                        onPressed: canEdit ? () => _deleteRule(r) : null,
                                        icon: Icon(Icons.delete_outline,
                                            color: canEdit ? SemanticColors.danger(context) : null),
                                      ),
                                    ],
                                  ),
                                ),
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

  Future<void> _deleteRule(LiveRule rule) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除 ${rule.chain} #${rule.lineNumber}'),
        content: Text(
          '将执行：iptables -D ${rule.chain} ${rule.lineNumber}\n\n'
          '目标 ${rule.target}　${rule.source} → ${rule.destination}\n\n'
          '仅影响当前运行时规则；防火墙重载后可能被恢复。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: SemanticColors.danger(ctx),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await c.deleteLiveRule(rule);
    }
  }

  Future<void> _editRule(LiveRule rule) async {
    String? initialArgs;
    try {
      initialArgs = await c.fetchLiveRuleArgs(rule);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取规则失败：$e')),
      );
      return;
    }
    if (!mounted) return;

    final result = await showDialog<_RuleEditorResult>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _RuleEditorDialog(
        chain: rule.chain,
        lineNumber: rule.lineNumber,
        initialArgs: initialArgs!,
      ),
    );
    if (result != null && mounted) {
      await c.replaceLiveRule(rule, result.args);
    }
  }

  Future<void> _addRule(String chain) async {
    final result = await showDialog<_RuleEditorResult>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _RuleEditorDialog(
        chain: chain,
        lineNumber: null,
        initialArgs: '-j DROP',
      ),
    );
    if (result != null && mounted) {
      await c.insertLiveRule(chain, result.args, append: result.append);
    }
  }
}

class _RuleEditorResult {
  const _RuleEditorResult({required this.args, this.append = false});

  final String args;

  /// 仅新增时有效：true=链尾 -A，false=链首 -I 1。
  final bool append;
}

/// 新增 / 编辑共用：基于 iptables 参数体字段化编辑。
class _RuleEditorDialog extends StatefulWidget {
  const _RuleEditorDialog({
    required this.chain,
    required this.initialArgs,
    this.lineNumber,
  });

  final String chain;

  /// 非空为编辑模式（-R）；为空为新增。
  final int? lineNumber;
  final String initialArgs;

  bool get isAdd => lineNumber == null;

  @override
  State<_RuleEditorDialog> createState() => _RuleEditorDialogState();
}

class _RuleEditorDialogState extends State<_RuleEditorDialog> {
  late final TextEditingController _protocol;
  late final TextEditingController _inIface;
  late final TextEditingController _outIface;
  late final TextEditingController _source;
  late final TextEditingController _destination;
  late final TextEditingController _target;
  late final TextEditingController _rest;
  late final TextEditingController _raw;
  bool _rawMode = false;
  bool _append = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final spec = IptablesRuleSpec.parse(widget.initialArgs, chain: widget.chain);
    _protocol = TextEditingController(text: spec.protocol);
    _inIface = TextEditingController(text: spec.inIface);
    _outIface = TextEditingController(text: spec.outIface);
    _source = TextEditingController(text: spec.source);
    _destination = TextEditingController(text: spec.destination);
    _target = TextEditingController(text: spec.target.isEmpty ? 'DROP' : spec.target);
    _rest = TextEditingController(text: spec.rest);
    _raw = TextEditingController(text: widget.initialArgs);
    for (final c in [_protocol, _inIface, _outIface, _source, _destination, _target, _rest, _raw]) {
      c.addListener(() {
        if (mounted) setState(() => _error = null);
      });
    }
  }

  @override
  void dispose() {
    _protocol.dispose();
    _inIface.dispose();
    _outIface.dispose();
    _source.dispose();
    _destination.dispose();
    _target.dispose();
    _rest.dispose();
    _raw.dispose();
    super.dispose();
  }

  String _buildArgs() {
    if (_rawMode) return _raw.text.trim();
    return IptablesRuleSpec(
      protocol: _protocol.text,
      inIface: _inIface.text,
      outIface: _outIface.text,
      source: _source.text,
      destination: _destination.text,
      target: _target.text,
      rest: _rest.text,
    ).toArgs();
  }

  String _previewCmd(String args) {
    if (widget.isAdd) {
      return _append
          ? 'iptables -A ${widget.chain} $args'
          : 'iptables -I ${widget.chain} 1 $args';
    }
    return 'iptables -R ${widget.chain} ${widget.lineNumber} $args';
  }

  void _submit() {
    final args = _buildArgs();
    final err = IptablesRuleSpec.validateArgs(args);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(
      context,
      _RuleEditorResult(args: args, append: widget.isAdd && _append),
    );
  }

  Widget _field(String label, TextEditingController c, {String? hint, int maxLines = 1}) {
    return TextField(
      controller: c,
      maxLines: maxLines,
      style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chain = widget.chain;
    final preview = _buildArgs();
    return AlertDialog(
      title: Text(widget.isAdd ? '新增规则 · $chain' : '编辑 $chain #${widget.lineNumber}'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '仅影响运行时规则；防火墙重载后可能恢复。',
                style: TextStyle(fontSize: 12, color: SemanticColors.muted(context)),
              ),
              if (widget.isAdd) ...[
                const SizedBox(height: 10),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('插入链首'), icon: Icon(Icons.vertical_align_top, size: 16)),
                    ButtonSegment(value: true, label: Text('追加链尾'), icon: Icon(Icons.vertical_align_bottom, size: 16)),
                  ],
                  selected: {_append},
                  onSelectionChanged: (s) => setState(() => _append = s.first),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  FilterChip(
                    label: const Text('字段编辑'),
                    selected: !_rawMode,
                    onSelected: (_) => setState(() {
                      if (_rawMode) {
                        final spec = IptablesRuleSpec.parse(_raw.text, chain: chain);
                        _protocol.text = spec.protocol;
                        _inIface.text = spec.inIface;
                        _outIface.text = spec.outIface;
                        _source.text = spec.source;
                        _destination.text = spec.destination;
                        _target.text = spec.target;
                        _rest.text = spec.rest;
                      }
                      _rawMode = false;
                      _error = null;
                    }),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('原始参数'),
                    selected: _rawMode,
                    onSelected: (_) => setState(() {
                      if (!_rawMode) _raw.text = _buildArgs();
                      _rawMode = true;
                      _error = null;
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_rawMode)
                _field(
                  widget.isAdd ? 'iptables 参数体' : 'iptables -R 参数体',
                  _raw,
                  maxLines: 5,
                  hint: '-s 1.2.3.4 -j DROP',
                )
              else ...[
                Row(
                  children: [
                    Expanded(child: _field('目标 (-j)', _target, hint: 'DROP / ACCEPT / 链名')),
                    const SizedBox(width: 8),
                    Expanded(child: _field('协议 (-p)', _protocol, hint: 'tcp / udp / all')),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _field('源地址 (-s)', _source, hint: '0.0.0.0/0')),
                    const SizedBox(width: 8),
                    Expanded(child: _field('目的地址 (-d)', _destination, hint: '0.0.0.0/0')),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _field('入接口 (-i)', _inIface, hint: '可空')),
                    const SizedBox(width: 8),
                    Expanded(child: _field('出接口 (-o)', _outIface, hint: '可空')),
                  ],
                ),
                const SizedBox(height: 8),
                _field('其余匹配', _rest, maxLines: 3, hint: '-m mac --mac-source …'),
              ],
              const SizedBox(height: 12),
              Text('将执行', style: TextStyle(fontSize: 12, color: SemanticColors.muted(context))),
              const SizedBox(height: 4),
              SelectableText(
                _previewCmd(preview),
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 11.5),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: SemanticColors.danger(context), fontSize: 12.5)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.isAdd ? '新增' : '应用'),
        ),
      ],
    );
  }
}

/// 规则目标：若指向另一条链则可点击跳转。
/// 链跳转历史中的一个位置。
class _ChainNavPoint {
  const _ChainNavPoint({
    required this.chain,
    this.lineNumber,
    this.packets = 0,
  });

  final String chain;
  final int? lineNumber;

  /// 引用规则的包计数（仅「被引用」入口使用）。
  final int packets;
}

/// 被引用入口：始终显示当前链的引用方，跳过去后可继续往上追。
class _ReferrerMenu extends StatelessWidget {
  const _ReferrerMenu({
    required this.items,
    required this.onJump,
  });

  final List<_ChainNavPoint> items;
  final ValueChanged<_ChainNavPoint> onJump;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (items.isEmpty) return const SizedBox.shrink();

    String pktLabel(int n) => '包 $n';

    if (items.length == 1) {
      final r = items.first;
      return TextButton.icon(
        onPressed: () => onJump(r),
        icon: Icon(Icons.reply, size: 16, color: scheme.primary),
        label: Text(
          '引用 ${r.chain} #${r.lineNumber} · ${pktLabel(r.packets)}',
          softWrap: false,
          style: TextStyle(
            fontFamily: 'Menlo',
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: scheme.primary,
          ),
        ),
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      );
    }

    final totalPkts = items.fold<int>(0, (s, e) => s + e.packets);

    return PopupMenuButton<_ChainNavPoint>(
      tooltip: '跳到引用位置（可连续往上追）',
      padding: EdgeInsets.zero,
      splashRadius: 18,
      offset: const Offset(0, 28),
      onSelected: onJump,
      itemBuilder: (ctx) => [
        for (final item in items)
          PopupMenuItem<_ChainNavPoint>(
            value: item,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${item.chain} #${item.lineNumber}',
                  softWrap: false,
                  style: const TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  pktLabel(item.packets),
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.reply, size: 16, color: scheme.primary),
            const SizedBox(width: 4),
            Text(
              '被引用 ${items.length} · ${pktLabel(totalPkts)}',
              softWrap: false,
              style: TextStyle(
                fontFamily: 'Menlo',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
            Icon(Icons.arrow_drop_down, size: 18, color: scheme.primary),
          ],
        ),
      ),
    );
  }
}

class _TargetCell extends StatelessWidget {
  const _TargetCell({
    required this.target,
    required this.isChainJump,
  });

  final String target;
  final bool isChainJump;

  @override
  Widget build(BuildContext context) {
    final Color color;
    if (target == 'DROP') {
      color = SemanticColors.danger(context);
    } else if (target == 'ACCEPT') {
      color = SemanticColors.ok(context);
    } else if (isChainJump) {
      color = Theme.of(context).colorScheme.primary;
    } else {
      color = SemanticColors.muted(context);
    }

    final pill = StatusPill(
      label: target,
      dense: true,
      icon: isChainJump ? Icons.subdirectory_arrow_right : null,
      color: color,
    );

    if (!isChainJump) return pill;
    return Tooltip(
      message: '跳转到 Chain $target',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: pill,
      ),
    );
  }
}

/// 链切换标签：按内容自适应宽度，避免 SegmentedButton 等宽拉伸。
class _ChainChips extends StatelessWidget {
  const _ChainChips({
    required this.chains,
    required this.selected,
    required this.countOf,
    required this.onSelected,
  });

  final List<String> chains;
  final String selected;
  final int Function(String chain) countOf;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final border = Theme.of(context).dividerColor;

    return ChipTheme(
      data: ChipTheme.of(context).copyWith(
        selectedColor: scheme.primary,
        backgroundColor: Colors.transparent,
        checkmarkColor: Colors.white,
        side: BorderSide(color: border),
        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 0),
        labelStyle: TextStyle(
          fontFamily: 'Menlo',
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
        secondaryLabelStyle: const TextStyle(
          fontFamily: 'Menlo',
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return Colors.transparent;
        }),
      ),
      child: Row(
        children: [
          for (var i = 0; i < chains.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            ChoiceChip(
              label: Text(
                '${chains[i]} ${countOf(chains[i])}',
                style: TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: chains[i] == selected ? Colors.white : scheme.onSurface,
                ),
              ),
              selected: chains[i] == selected,
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              side: BorderSide(
                color: chains[i] == selected ? scheme.primary : border,
              ),
              onSelected: (_) => onSelected(chains[i]),
            ),
          ],
        ],
      ),
    );
  }
}
