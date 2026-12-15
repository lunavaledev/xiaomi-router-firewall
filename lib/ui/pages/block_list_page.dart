/// 封禁列表页。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../../services/block_list_rules.dart';
import '../../services/domain_string_rules.dart';
import '../theme.dart';
import '../widgets/common.dart';

class BlockListPage extends StatelessWidget {
  const BlockListPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    // 列表 / 快照命中 / 连接态各自切片；不再挂整棵 AppController
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.targetsTick,
        controller.snapshotTick,
        controller.sessionTick,
      ]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = controller;
    final snap = c.snapshot;
    final targets = c.targets;
    final domains = c.domains;

    final enabledIps = targets.where((t) => t.enabled).toList();
    final enabledDomains = domains.where((t) => t.enabled).toList();
    final enabledTotal = enabledIps.length + enabledDomains.length;
    final listTotal = targets.length + domains.length;

    final liveIp = snap == null ? 0 : enabledIps.where((t) => snap.forwardBlocked(t.ip)).length;
    final liveDomain =
        snap == null ? 0 : enabledDomains.where((t) => DomainStringRules.fullyLive(snap, t)).length;
    final persistIp = snap == null ? 0 : enabledIps.where((t) => snap.persisted(t.ip)).length;
    final persistDomain =
        snap == null ? 0 : enabledDomains.where((t) => DomainStringRules.fullyPersisted(snap, t)).length;

    final gaps = snap == null ? null : c.countHealGaps(snap);
    final riskCount = gaps == null ? 0 : gaps.liveGaps + gaps.persistGaps;

    // IP + 域名命中合计（不含列表外的其他 DROP 规则）。
    final hitTotal = snap == null
        ? 0
        : enabledIps.fold<int>(0, (s, t) => s + snap.hitPackets(t.ip)) +
            enabledDomains.fold<int>(0, (s, t) => s + DomainStringRules.hitPackets(snap, t));

    return Padding(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 概览：IP/域名封禁目标
          Row(
            children: [
              _StatCard(
                label: '封禁目标',
                value: '$enabledTotal',
                unit: '/ $listTotal 条',
                icon: Icons.block,
                color: SemanticColors.danger(context),
              ),
              const SizedBox(width: 10),
              _StatCard(
                label: '已生效',
                value: '${liveIp + liveDomain}',
                unit: '条',
                icon: Icons.swap_horiz,
                color: SemanticColors.info(context),
              ),
              const SizedBox(width: 10),
              _StatCard(
                label: '累计命中',
                value: '$hitTotal',
                unit: '包',
                icon: Icons.bolt_outlined,
                color: hitTotal > 0 ? SemanticColors.danger(context) : SemanticColors.muted(context),
              ),
              const SizedBox(width: 10),
              _StatCard(
                label: '已持久化',
                value: '${persistIp + persistDomain}',
                unit: '条',
                icon: Icons.save_outlined,
                color: SemanticColors.ok(context),
              ),
            ],
          ),
          if (snap != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'IP ${enabledIps.length} · 域名 ${enabledDomains.length} · 更新于 ${formatHms(snap.takenAt)}'
                      '${riskCount > 0 ? ' · 待修复 $riskCount' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: SemanticColors.muted(context)),
                    ),
                  ),
                  if (riskCount > 0) ...[
                    const SizedBox(width: 8),
                    Tooltip(
                      message:
                          gaps!.hitLogGaps > 0
                              ? '生效缺 ${gaps.liveGaps}（LOG ${gaps.hitLogGaps}）· 持久化缺 ${gaps.persistGaps}'
                              : '生效缺 ${gaps.liveGaps} · 持久化缺 ${gaps.persistGaps}',
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                        onPressed: c.busy || !c.connected ? null : () => c.healAll(),
                        icon: const Icon(Icons.healing_outlined, size: 15),
                        label: const Text('一键愈合'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (!c.connected)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _Hint(
                icon: Icons.info_outline,
                text: '当前未连接，改动先保存在本地；连接后会自动下发。',
                color: SemanticColors.warn(context),
              ),
            ),
          const SizedBox(height: 10),
          Expanded(
            child: _BlockListsPane(host: this, controller: c),
          ),
        ],
      ),
    );
  }

  Future<void> _clearCounters(BuildContext context, AppController c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空计数'),
        content: const Text(
          '将清空当前命中计数，不影响已有封禁规则。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清空')),
        ],
      ),
    );
    if (ok == true) await c.clearCounters();
  }

  Future<void> _openAdd(BuildContext context, AppController c) async {
    final result = await showDialog<_AddTargetsResult>(
      context: context,
      builder: (_) => _AddTargetsDialog(existingIps: {for (final t in c.targets) t.ip}),
    );
    if (result == null || result.targets.isEmpty) return;
    final added = await c.addTargetsBatch(result.targets);
    if (!context.mounted) return;
    final parts = <String>[
      '已新增 $added 条',
      if (result.invalidCount > 0) '无效 ${result.invalidCount} 行',
      if (result.existingCount > 0) '重复（已在列表）${result.existingCount} 条',
      if (result.duplicateCount > 0) '粘贴重复 ${result.duplicateCount} 条',
    ];
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(parts.join(' · '))));
  }

  Future<void> _openAddDomain(BuildContext context, AppController c) async {
    final result = await showDialog<_AddDomainsResult>(
      context: context,
      builder: (_) => _AddDomainsDialog(
        existingDomains: {
          for (final t in c.domains) DomainStringRules.normalize(t.domain),
        },
      ),
    );
    if (result == null || result.targets.isEmpty) return;
    final added = await c.addDomainsBatch(result.targets);
    if (!context.mounted) return;
    final parts = <String>[
      '已新增 $added 条',
      if (result.invalidCount > 0) '无效 ${result.invalidCount} 行',
      if (result.existingCount > 0) '重复（已在列表）${result.existingCount} 条',
      if (result.duplicateCount > 0) '粘贴重复 ${result.duplicateCount} 条',
    ];
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(parts.join(' · '))));
  }

  Future<void> _exportRules(BuildContext context, AppController c) async {
    if (c.targets.isEmpty && c.domains.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('列表为空，无需导出')),
      );
      return;
    }
    try {
      final text = BlockListRules.encode(c.targets, domains: c.domains);
      final stamp = DateTime.now();
      final name =
          '封禁规则_${stamp.year}${_pad2(stamp.month)}${_pad2(stamp.day)}_${_pad2(stamp.hour)}${_pad2(stamp.minute)}.rules';
      final uri = await FilePicker.saveFile(
        dialogTitle: '导出规则',
        fileName: name,
        bytes: Uint8List.fromList(utf8.encode(text)),
        mimeType: 'application/octet-stream',
      );
      if (!context.mounted) return;
      if (uri == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已导出 IP ${c.targets.length} / 域名 ${c.domains.length} 条',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出规则失败：$e')),
      );
    }
  }

  Future<void> _importRules(BuildContext context, AppController c) async {
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '导入规则',
        type: FileType.custom,
        allowedExtensions: const ['rules'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      final parsed = BlockListRules.decode(text);
      if (!context.mounted) return;
      if (parsed.targets.isEmpty && parsed.domains.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              parsed.invalidCount > 0
                  ? '未解析到有效规则（无效 ${parsed.invalidCount} 行）'
                  : '规则文件中没有可导入的 IP / 域名',
            ),
          ),
        );
        return;
      }

      final existingIps = {for (final t in c.targets) t.ip};
      final freshIps = parsed.targets.where((t) => !existingIps.contains(t.ip)).toList();
      final alreadyIps = parsed.targets.length - freshIps.length;

      final existingDomains = {
        for (final t in c.domains) DomainStringRules.normalize(t.domain),
      };
      final freshDomains = parsed.domains
          .where((t) => !existingDomains.contains(DomainStringRules.normalize(t.domain)))
          .toList();
      final alreadyDomains = parsed.domains.length - freshDomains.length;

      if (freshIps.isEmpty && freshDomains.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '全部已在列表中（IP ${parsed.targets.length} / 域名 ${parsed.domains.length}）',
            ),
          ),
        );
        return;
      }

      final addedIps = freshIps.isEmpty ? 0 : await c.addTargetsBatch(freshIps);
      final addedDomains = freshDomains.isEmpty ? 0 : await c.addDomainsBatch(freshDomains);
      if (!context.mounted) return;
      final parts = <String>[
        if (addedIps > 0) '导入 IP $addedIps',
        if (addedDomains > 0) '导入域名 $addedDomains',
        if (parsed.invalidCount > 0) '无效 ${parsed.invalidCount} 行',
        if (parsed.duplicateCount > 0) '文件内重复 ${parsed.duplicateCount}',
        if (alreadyIps + alreadyDomains > 0) '已存在 ${alreadyIps + alreadyDomains}',
      ];
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(parts.join(' · '))));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导入规则失败：$e')),
      );
    }
  }

  String _pad2(int v) => v.toString().padLeft(2, '0');
}

/// IP / 域名两个列表共用一块弹性高度，用 Tab 切换，避免双 Expanded 挤爆矮窗口。
class _BlockListsPane extends StatefulWidget {
  const _BlockListsPane({required this.host, required this.controller});

  final BlockListPage host;
  final AppController controller;

  @override
  State<_BlockListsPane> createState() => _BlockListsPaneState();
}

class _BlockListsPaneState extends State<_BlockListsPane> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  final _searchCtl = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _tabs.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final c = widget.controller;
    final targets = c.targets;
    final onIp = _tabs.index == 0;
    final q = _query.trim().toLowerCase();
    // 按添加时间新→旧；同秒再按 IP/域名稳定排序。
    final filteredTargets = (q.isEmpty
            ? List<BlockTarget>.from(targets)
            : targets
                .where((t) =>
                    t.ip.toLowerCase().contains(q) || t.note.toLowerCase().contains(q))
                .toList())
          ..sort((a, b) {
            final byTime = b.createdAt.compareTo(a.createdAt);
            return byTime != 0 ? byTime : a.ip.compareTo(b.ip);
          });
    final filteredDomains = (q.isEmpty
            ? List<DomainBlock>.from(c.domains)
            : c.domains
                .where((t) =>
                    t.domain.toLowerCase().contains(q) || t.note.toLowerCase().contains(q))
                .toList())
          ..sort((a, b) {
            final byTime = b.createdAt.compareTo(a.createdAt);
            return byTime != 0 ? byTime : a.domain.compareTo(b.domain);
          });

    final toolbarBtnStyle = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      textStyle: const TextStyle(fontSize: 12),
    );

    return SectionCard(
      expand: true,
      title: '封禁列表',
      padding: AppTokens.sectionPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              height: 32,
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelPadding: const EdgeInsets.symmetric(horizontal: 12),
                tabs: [
                  Tab(text: 'IP（${targets.length}）'),
                  Tab(text: '域名（${c.domains.length}）'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 200,
                height: 32,
                child: TextField(
                  controller: _searchCtl,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: onIp ? '搜索 IP / 备注' : '搜索域名 / 备注',
                    prefixIcon: const Icon(Icons.search, size: 16),
                    prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    suffixIcon: q.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清除',
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              _searchCtl.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close, size: 14),
                          ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              OutlinedButton.icon(
                style: toolbarBtnStyle,
                onPressed: () => onIp
                    ? host._openAdd(context, c)
                    : host._openAddDomain(context, c),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('新增'),
              ),
              OutlinedButton.icon(
                style: toolbarBtnStyle,
                onPressed: () => host._exportRules(context, c),
                icon: const Icon(Icons.upload_file_outlined, size: 16),
                label: const Text('导出规则'),
              ),
              OutlinedButton.icon(
                style: toolbarBtnStyle,
                onPressed: () => host._importRules(context, c),
                icon: const Icon(Icons.file_open_outlined, size: 16),
                label: const Text('导入规则'),
              ),
              OutlinedButton.icon(
                style: toolbarBtnStyle,
                onPressed: c.busy || !c.connected ? null : () => c.syncListFromRouter(),
                icon: const Icon(Icons.cloud_download_outlined, size: 16),
                label: const Text('从路由器同步'),
              ),
              OutlinedButton.icon(
                style: toolbarBtnStyle,
                onPressed:
                    c.busy || !c.connected ? null : () => host._clearCounters(context, c),
                icon: const Icon(Icons.restart_alt, size: 16),
                label: const Text('清空计数'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                targets.isEmpty
                    ? EmptyState(
                        icon: Icons.shield_outlined,
                        title: '尚未配置封禁目标',
                        hint: '新增 IP 或导入规则。',
                        action: OutlinedButton.icon(
                          onPressed: () => host._openAdd(context, c),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('新增'),
                        ),
                      )
                    : filteredTargets.isEmpty
                        ? const EmptyState(
                            icon: Icons.search_off,
                            title: '没有匹配的 IP',
                            hint: '无匹配结果。',
                          )
                        : SingleChildScrollView(
                            child: _TargetTable(controller: c, items: filteredTargets),
                          ),
                c.domains.isEmpty
                    ? EmptyState(
                        icon: Icons.language_outlined,
                        title: '尚未配置域名拦截',
                        hint: '新增域名或导入规则。',
                        action: OutlinedButton.icon(
                          onPressed: () => host._openAddDomain(context, c),
                          icon: const Icon(Icons.add, size: 16),
                          label: const Text('新增'),
                        ),
                      )
                    : filteredDomains.isEmpty
                        ? const EmptyState(
                            icon: Icons.search_off,
                            title: '没有匹配的域名',
                            hint: '无匹配结果。',
                          )
                        : SingleChildScrollView(
                            child: _DomainTable(controller: c, items: filteredDomains),
                          ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HitCell extends StatelessWidget {
  const _HitCell({required this.packets});

  final int packets;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final hot = packets > 0;
    return Text(
      '$packets',
      style: TextStyle(
        fontFamily: 'Menlo',
        fontSize: 12.5,
        fontWeight: hot ? FontWeight.w700 : FontWeight.w500,
        color: hot ? SemanticColors.danger(context) : muted,
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.unit,
    required this.icon,
    required this.color,
  });

  final String label;
  final String value;
  final String unit;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return Expanded(
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: color.withValues(alpha: 0.85), width: 3)),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 13, color: color),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(fontSize: 11, color: muted, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                RichText(
                  text: TextSpan(
                    children: [
                      TextSpan(
                        text: value,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: color,
                          height: 1,
                          letterSpacing: -0.4,
                        ),
                      ),
                      TextSpan(text: '  $unit', style: TextStyle(fontSize: 11, color: muted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: color, height: 1.35))),
        ],
      ),
    );
  }
}

class _TargetTable extends StatelessWidget {
  const _TargetTable({required this.controller, required this.items});

  final AppController controller;
  final List<BlockTarget> items;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final snap = c.snapshot;
    final muted = SemanticColors.muted(context);

    // 表格按内容收缩会在右侧留白；强制至少占满父宽度，备注列吃掉多余空间。
    return StretchWidth(
      builder: (context, avail) {
        // IP≈150 + 添加时间≈140 + FORWARD/持久化/命中≈220 + 操作≈150 + 边距/间距≈80
        final noteWidth = flexColumnWidth(avail, reserved: 740, min: 140, max: 1200);
        return DataTable(
          headingRowHeight: 28,
          dataRowMinHeight: 28,
          dataRowMaxHeight: 30,
          horizontalMargin: 8,
          columnSpacing: 22,
          columns: const [
            DataColumn(label: Text('IP 地址')),
            DataColumn(label: Text('备注')),
            DataColumn(label: Text('添加时间')),
            DataColumn(label: Text('生效')),
            DataColumn(label: Text('持久化')),
            DataColumn(label: Text('命中')),
            DataColumn(label: Text('操作')),
          ],
          rows: [
            for (final t in items)
              DataRow(
                key: ValueKey(t.ip),
                cells: [
                DataCell(
                  Row(children: [
                    Icon(Icons.block,
                        size: 13,
                        color: t.enabled ? SemanticColors.danger(context) : muted),
                    const SizedBox(width: 6),
                    SelectableText(t.ip,
                        style: const TextStyle(
                            fontFamily: 'Menlo', fontSize: 12.5, fontWeight: FontWeight.w600)),
                  ]),
                ),
                DataCell(SizedBox(
                  width: noteWidth,
                  child: Text(t.note.isEmpty ? '—' : t.note,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: t.note.isEmpty ? muted : null)),
                )),
                DataCell(Text(
                  formatYmdHms(t.createdAt),
                  style: TextStyle(fontSize: 12, color: muted, fontFamily: 'Menlo'),
                )),
                DataCell(_mark(snap?.forwardBlocked(t.ip), context)),
                DataCell(_mark(snap?.persisted(t.ip), context)),
                DataCell(_HitCell(packets: snap?.hitPackets(t.ip) ?? 0)),
                DataCell(Row(children: [
                  IconButton(
                    style: compactIconButtonStyle,
                    tooltip: '编辑',
                    onPressed: () async {
                      final r = await showDialog<BlockTarget>(
                        context: context,
                        builder: (_) => _TargetEditor(existing: t),
                      );
                      if (r != null) unawaited(c.updateTarget(t, r));
                    },
                    icon: const Icon(Icons.edit_outlined, size: 16),
                  ),
                  IconButton(
                    style: compactIconButtonStyle,
                    tooltip: '应用封禁',
                    onPressed: !c.connected ? null : () => unawaited(c.applyTarget(t)),
                    icon: const Icon(Icons.shield_outlined, size: 16),
                  ),
                  IconButton(
                    style: compactIconButtonStyle,
                    tooltip: '解除封禁',
                    onPressed: c.busy ? null : () => c.unblockTarget(t),
                    icon: const Icon(Icons.lock_open_outlined, size: 16),
                  ),
                  IconButton(
                    style: compactIconButtonStyle,
                    tooltip: '从列表移除',
                    onPressed: c.busy ? null : () => c.removeFromList(t),
                    icon: const Icon(Icons.delete_outline, size: 16),
                  ),
                ])),
              ]),
          ],
        );
      },
    );
  }

  Widget _mark(bool? state, BuildContext ctx) {
    if (state == null) {
      return Text('—', style: TextStyle(fontSize: 12, color: SemanticColors.muted(ctx)));
    }
    return StatusPill(
      label: state ? 'DROP' : '缺失',
      dense: true,
      color: state ? SemanticColors.ok(ctx) : SemanticColors.warn(ctx),
    );
  }
}

class _AddTargetsResult {
  const _AddTargetsResult({
    required this.targets,
    required this.invalidCount,
    required this.duplicateCount,
    required this.existingCount,
  });

  final List<BlockTarget> targets;
  final int invalidCount;
  final int duplicateCount;
  final int existingCount;
}

/// 统一新增：可填 1 个 IP，也可多行批量粘贴。
class _AddTargetsDialog extends StatefulWidget {
  const _AddTargetsDialog({required this.existingIps});

  final Set<String> existingIps;

  @override
  State<_AddTargetsDialog> createState() => _AddTargetsDialogState();
}

class _AddTargetsDialogState extends State<_AddTargetsDialog> {
  late final TextEditingController _text;
  late final TextEditingController _note;
  String? _preview;
  String? _hint;
  bool _hintIsWarn = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController();
    _note = TextEditingController();
  }

  @override
  void dispose() {
    _text.dispose();
    _note.dispose();
    super.dispose();
  }

  bool _isIpv4(String v) {
    final parts = v.trim().split('.');
    if (parts.length != 4) return false;
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return false;
    }
    return true;
  }

  _AddTargetsResult _parse() {
    final note = _note.text.trim();
    final existing = widget.existingIps;
    final seen = <String>{};
    final targets = <BlockTarget>[];
    var invalid = 0;
    var dupInPaste = 0;
    var already = 0;

    for (final raw in _text.text.split(RegExp(r'\r?\n'))) {
      var line = raw.trim();
      if (line.isEmpty) continue;
      // 允许 "IP 备注" / "IP,备注" / "IP#备注"，只取第一个 token 当 IP
      line = line.split(RegExp(r'[\s,#;]+')).first.trim();
      if (line.isEmpty) continue;
      if (!_isIpv4(line)) {
        invalid++;
        continue;
      }
      if (seen.contains(line)) {
        dupInPaste++;
        continue;
      }
      seen.add(line);
      if (existing.contains(line)) {
        already++;
        continue;
      }
      targets.add(BlockTarget(ip: line, note: note));
    }
    return _AddTargetsResult(
      targets: targets,
      invalidCount: invalid,
      duplicateCount: dupInPaste,
      existingCount: already,
    );
  }

  String _statusText(_AddTargetsResult r) {
    final parts = <String>['可新增 ${r.targets.length} 条'];
    if (r.invalidCount > 0) parts.add('无效 ${r.invalidCount}');
    if (r.duplicateCount > 0) parts.add('粘贴重复 ${r.duplicateCount}');
    if (r.existingCount > 0) parts.add('列表重复 ${r.existingCount}');
    return parts.join(' · ');
  }

  String _emptySubmitHint(_AddTargetsResult r) {
    final skipped = r.duplicateCount + r.existingCount;
    if (skipped > 0 && r.invalidCount == 0) {
      if (r.existingCount == 1 && r.duplicateCount == 0) {
        return '重复：该 IP 已存在，未新增';
      }
      if (r.existingCount > 0 && r.duplicateCount > 0) {
        return '重复：列表已有 ${r.existingCount} 条，粘贴内重复 ${r.duplicateCount} 条';
      }
      if (r.existingCount > 0) {
        return '重复：这 ${r.existingCount} 条 IP 已在列表中，未新增';
      }
      return '重复：粘贴内容内有 ${r.duplicateCount} 条重复，未新增';
    }
    if (r.invalidCount > 0) {
      return skipped > 0
          ? '没有可新增的有效 IP（无效 ${r.invalidCount}，重复 $skipped）'
          : '没有可新增的有效 IP（无效 ${r.invalidCount} 行）';
    }
    return '请先输入至少一个 IP';
  }

  void _refreshPreview() {
    final r = _parse();
    final skipped = r.duplicateCount + r.existingCount;
    setState(() {
      _hint = null;
      _preview = _statusText(r);
      _hintIsWarn = skipped > 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final warn = SemanticColors.warn(context);
    final tip = _hint ?? _preview;
    final tipColor = _hint != null
        ? SemanticColors.danger(context)
        : (_hintIsWarn ? warn : muted);
    return AlertDialog(
      title: const Text('新增'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '每行一个 IP；重复或已存在的会自动跳过。',
              style: TextStyle(fontSize: 12.5, color: muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              maxLines: 10,
              autofocus: true,
              onChanged: (_) => _refreshPreview(),
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5, height: 1.45),
              decoration: InputDecoration(
                labelText: 'IP',
                alignLabelWithHint: true,
                hintText: '192.168.31.10\n192.168.31.20',
                errorText: _hint,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              decoration: const InputDecoration(
                labelText: '备注（可选）',
                hintText: '单个或多个 IP 共用此备注',
              ),
            ),
            if (tip != null && _hint == null) ...[
              const SizedBox(height: 10),
              Text(tip, style: TextStyle(fontSize: 12, color: tipColor)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final r = _parse();
            if (r.targets.isEmpty) {
              setState(() {
                _hint = _emptySubmitHint(r);
                _preview = _statusText(r);
                _hintIsWarn = true;
              });
              return;
            }
            Navigator.pop(context, r);
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}

class _TargetEditor extends StatefulWidget {
  const _TargetEditor({required this.existing});

  final BlockTarget existing;

  @override
  State<_TargetEditor> createState() => _TargetEditorState();
}

class _TargetEditorState extends State<_TargetEditor> {
  late final TextEditingController _ip;
  late final TextEditingController _note;

  @override
  void initState() {
    super.initState();
    _ip = TextEditingController(text: widget.existing.ip);
    _note = TextEditingController(text: widget.existing.note);
  }

  @override
  void dispose() {
    _ip.dispose();
    _note.dispose();
    super.dispose();
  }

  String? _validateIp(String v) {
    final parts = v.trim().split('.');
    if (parts.length != 4) return '请输入合法的 IPv4 地址';
    for (final p in parts) {
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return '请输入合法的 IPv4 地址';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑封禁目标'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _ip,
              enabled: false,
              decoration: const InputDecoration(labelText: 'IP 地址', hintText: '192.168.31.165'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _note,
              decoration: const InputDecoration(
                labelText: '备注',
                hintText: '例如：LAN 疑似目标设备 / eth1 WAN 侧残留 ARP',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final err = _validateIp(_ip.text);
            if (err != null) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
              return;
            }
            Navigator.pop(
              context,
              BlockTarget(
                ip: _ip.text.trim(),
                note: _note.text.trim(),
                mac: '',
                blockInput: false,
                enabled: widget.existing.enabled,
                createdAt: widget.existing.createdAt,
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _DomainTable extends StatelessWidget {
  const _DomainTable({required this.controller, required this.items});

  final AppController controller;
  final List<DomainBlock> items;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final snap = c.snapshot;
    final muted = SemanticColors.muted(context);

    return StretchWidth(
      builder: (context, avail) {
        final noteWidth = flexColumnWidth(avail, reserved: 860, min: 100, max: 800);
        return DataTable(
          headingRowHeight: 28,
          dataRowMinHeight: 28,
          dataRowMaxHeight: 30,
          horizontalMargin: 8,
          columnSpacing: 18,
          columns: const [
            DataColumn(label: Text('域名')),
            DataColumn(label: Text('备注')),
            DataColumn(label: Text('添加时间')),
            DataColumn(label: Text('通道')),
            DataColumn(label: Text('匹配')),
            DataColumn(label: Text('运行时')),
            DataColumn(label: Text('持久化')),
            DataColumn(label: Text('命中')),
            DataColumn(label: Text('操作')),
          ],
          rows: [
            for (final t in items)
              DataRow(
                key: ValueKey(t.domain),
                cells: [
                  DataCell(
                    Row(children: [
                      Icon(Icons.language_outlined,
                          size: 13,
                          color: t.enabled ? SemanticColors.danger(context) : muted),
                      const SizedBox(width: 6),
                      SelectableText(t.domain,
                          style: const TextStyle(
                              fontFamily: 'Menlo', fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                  DataCell(SizedBox(
                    width: noteWidth,
                    child: Text(t.note.isEmpty ? '—' : t.note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: t.note.isEmpty ? muted : null)),
                  )),
                  DataCell(Text(
                    formatYmdHms(t.createdAt),
                    style: TextStyle(fontSize: 12, color: muted, fontFamily: 'Menlo'),
                  )),
                  DataCell(_channelChips(context, t)),
                  DataCell(Text(
                    t.matchMode.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: t.matchMode == DomainMatchMode.exact
                          ? SemanticColors.info(context)
                          : muted,
                    ),
                  )),
                  DataCell(_domainMark(
                    snap == null ? null : DomainStringRules.fullyLive(snap, t),
                    context,
                  )),
                  DataCell(_domainMark(
                    snap == null ? null : DomainStringRules.fullyPersisted(snap, t),
                    context,
                  )),
                  DataCell(_HitCell(
                    packets: snap == null ? 0 : DomainStringRules.hitPackets(snap, t),
                  )),
                  DataCell(Row(children: [
                    IconButton(
                      style: compactIconButtonStyle,
                      tooltip: '编辑',
                      onPressed: () async {
                        final r = await showDialog<DomainBlock>(
                          context: context,
                          builder: (_) => _DomainEditor(existing: t),
                        );
                        if (r != null) unawaited(c.updateDomain(t, r));
                      },
                      icon: const Icon(Icons.edit_outlined, size: 16),
                    ),
                    IconButton(
                      style: compactIconButtonStyle,
                      tooltip: '应用拦截',
                      onPressed: !c.connected ? null : () => unawaited(c.applyDomain(t)),
                      icon: const Icon(Icons.shield_outlined, size: 16),
                    ),
                    IconButton(
                      style: compactIconButtonStyle,
                      tooltip: '解除拦截',
                      onPressed: c.busy ? null : () => c.unblockDomain(t),
                      icon: const Icon(Icons.lock_open_outlined, size: 16),
                    ),
                    IconButton(
                      style: compactIconButtonStyle,
                      tooltip: '从列表移除',
                      onPressed: c.busy ? null : () => c.removeDomain(t),
                      icon: const Icon(Icons.delete_outline, size: 16),
                    ),
                  ])),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _channelChips(BuildContext context, DomainBlock t) {
    final muted = SemanticColors.muted(context);
    final on = SemanticColors.info(context);
    Widget chip(String label, bool enabled) => Padding(
          padding: const EdgeInsets.only(right: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: enabled ? on : muted.withValues(alpha: 0.55),
            ),
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        chip('DNS', t.blockDns),
        chip('HTTP', t.blockHttp),
        chip('HTTPS', t.blockHttps),
      ],
    );
  }

  Widget _domainMark(bool? state, BuildContext ctx) {
    if (state == null) {
      return Text('—', style: TextStyle(fontSize: 12, color: SemanticColors.muted(ctx)));
    }
    return StatusPill(
      label: state ? '生效' : '缺失',
      dense: true,
      color: state ? SemanticColors.ok(ctx) : SemanticColors.warn(ctx),
    );
  }
}

class _AddDomainsResult {
  const _AddDomainsResult({
    required this.targets,
    required this.invalidCount,
    required this.duplicateCount,
    required this.existingCount,
  });

  final List<DomainBlock> targets;
  final int invalidCount;
  final int duplicateCount;
  final int existingCount;
}

class _AddDomainsDialog extends StatefulWidget {
  const _AddDomainsDialog({required this.existingDomains});

  final Set<String> existingDomains;

  @override
  State<_AddDomainsDialog> createState() => _AddDomainsDialogState();
}

class _AddDomainsDialogState extends State<_AddDomainsDialog> {
  late final TextEditingController _text;
  late final TextEditingController _note;
  bool _dns = true;
  bool _http = true;
  bool _https = true;
  DomainMatchMode _matchMode = DomainMatchMode.loose;
  String? _preview;
  String? _hint;
  bool _hintIsWarn = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController();
    _note = TextEditingController();
  }

  @override
  void dispose() {
    _text.dispose();
    _note.dispose();
    super.dispose();
  }

  _AddDomainsResult _parse() {
    final note = _note.text.trim();
    final existing = widget.existingDomains;
    final seen = <String>{};
    final targets = <DomainBlock>[];
    var invalid = 0;
    var dupInPaste = 0;
    var already = 0;

    for (final raw in _text.text.split(RegExp(r'\r?\n'))) {
      var line = raw.trim();
      if (line.isEmpty) continue;
      line = line.split(RegExp(r'[\s,#;]+')).first.trim();
      if (line.isEmpty) continue;
      final name = DomainStringRules.normalize(line);
      if (!DomainStringRules.isValidDomain(name)) {
        invalid++;
        continue;
      }
      if (seen.contains(name)) {
        dupInPaste++;
        continue;
      }
      seen.add(name);
      if (existing.contains(name)) {
        already++;
        continue;
      }
      targets.add(DomainBlock(
        domain: name,
        note: note,
        blockDns: _dns,
        blockHttp: _http,
        blockHttps: _https,
        matchMode: _matchMode,
      ));
    }
    return _AddDomainsResult(
      targets: targets,
      invalidCount: invalid,
      duplicateCount: dupInPaste,
      existingCount: already,
    );
  }

  String _statusText(_AddDomainsResult r) {
    final parts = <String>['可新增 ${r.targets.length} 条'];
    if (r.invalidCount > 0) parts.add('无效 ${r.invalidCount}');
    if (r.duplicateCount > 0) parts.add('粘贴重复 ${r.duplicateCount}');
    if (r.existingCount > 0) parts.add('列表重复 ${r.existingCount}');
    return parts.join(' · ');
  }

  String _emptySubmitHint(_AddDomainsResult r) {
    final skipped = r.duplicateCount + r.existingCount;
    if (skipped > 0 && r.invalidCount == 0) {
      if (r.existingCount == 1 && r.duplicateCount == 0) {
        return '重复：该域名已存在，未新增';
      }
      if (r.existingCount > 0 && r.duplicateCount > 0) {
        return '重复：列表已有 ${r.existingCount} 条，粘贴内重复 ${r.duplicateCount} 条';
      }
      if (r.existingCount > 0) {
        return '重复：这 ${r.existingCount} 条域名已在列表中，未新增';
      }
      return '重复：粘贴内容内有 ${r.duplicateCount} 条重复，未新增';
    }
    if (r.invalidCount > 0) {
      return skipped > 0
          ? '没有可新增的有效域名（无效 ${r.invalidCount}，重复 $skipped）'
          : '没有可新增的有效域名（无效 ${r.invalidCount} 行）';
    }
    return '请先输入至少一个域名';
  }

  void _refreshPreview() {
    final r = _parse();
    final skipped = r.duplicateCount + r.existingCount;
    setState(() {
      _hint = null;
      _preview = _statusText(r);
      _hintIsWarn = skipped > 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final warn = SemanticColors.warn(context);
    final tip = _hint ?? _preview;
    final tipColor = _hint != null
        ? SemanticColors.danger(context)
        : (_hintIsWarn ? warn : muted);
    return AlertDialog(
      title: const Text('新增'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '每行一个域名；也可直接粘贴带 https:// 的网址。',
              style: TextStyle(fontSize: 12.5, color: muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              maxLines: 8,
              autofocus: true,
              onChanged: (_) => _refreshPreview(),
              style: const TextStyle(fontFamily: 'Menlo', fontSize: 12.5, height: 1.45),
              decoration: InputDecoration(
                labelText: '域名',
                alignLabelWithHint: true,
                hintText: 'example.com\ncdn.example.org',
                errorText: _hint,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              decoration: const InputDecoration(
                labelText: '备注（可选）',
                hintText: '单个或多个域名共用此备注',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              children: [
                FilterChip(
                  label: const Text('DNS'),
                  selected: _dns,
                  onSelected: (v) => setState(() => _dns = v),
                ),
                FilterChip(
                  label: const Text('HTTP Host'),
                  selected: _http,
                  onSelected: (v) => setState(() => _http = v),
                ),
                FilterChip(
                  label: const Text('HTTPS SNI'),
                  selected: _https,
                  onSelected: (v) => setState(() => _https = v),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('匹配方式', style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              children: [
                FilterChip(
                  label: const Text('含子域'),
                  selected: _matchMode == DomainMatchMode.loose,
                  onSelected: (_) => setState(() => _matchMode = DomainMatchMode.loose),
                ),
                FilterChip(
                  label: const Text('精准'),
                  selected: _matchMode == DomainMatchMode.exact,
                  onSelected: (_) => setState(() => _matchMode = DomainMatchMode.exact),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _matchMode == DomainMatchMode.exact
                    ? '精准：只拦该完整域名，不覆盖子域'
                    : '含子域：父域会一并拦截其子域（默认）',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
            if (!_dns && !_http && !_https)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('至少勾选一个通道', style: TextStyle(fontSize: 12, color: SemanticColors.danger(context))),
              ),
            if (tip != null && _hint == null) ...[
              const SizedBox(height: 10),
              Text(tip, style: TextStyle(fontSize: 12, color: tipColor)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            if (!_dns && !_http && !_https) {
              setState(() {
                _hint = '请至少勾选 DNS / HTTP / HTTPS 之一';
              });
              return;
            }
            final r = _parse();
            if (r.targets.isEmpty) {
              setState(() {
                _hint = _emptySubmitHint(r);
                _preview = _statusText(r);
                _hintIsWarn = true;
              });
              return;
            }
            Navigator.pop(context, r);
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}

class _DomainEditor extends StatefulWidget {
  const _DomainEditor({required this.existing});

  final DomainBlock existing;

  @override
  State<_DomainEditor> createState() => _DomainEditorState();
}

class _DomainEditorState extends State<_DomainEditor> {
  late final TextEditingController _domain;
  late final TextEditingController _note;
  late bool _dns;
  late bool _http;
  late bool _https;
  late DomainMatchMode _matchMode;

  @override
  void initState() {
    super.initState();
    _domain = TextEditingController(text: widget.existing.domain);
    _note = TextEditingController(text: widget.existing.note);
    _dns = widget.existing.blockDns;
    _http = widget.existing.blockHttp;
    _https = widget.existing.blockHttps;
    _matchMode = widget.existing.matchMode;
  }

  @override
  void dispose() {
    _domain.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑域名拦截'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _domain,
              enabled: false,
              decoration: const InputDecoration(labelText: '域名'),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _note,
              decoration: const InputDecoration(
                labelText: '备注',
                hintText: '例如：广告域名 / 追踪域名',
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 4,
              children: [
                FilterChip(
                  label: const Text('DNS'),
                  selected: _dns,
                  onSelected: (v) => setState(() => _dns = v),
                ),
                FilterChip(
                  label: const Text('HTTP Host'),
                  selected: _http,
                  onSelected: (v) => setState(() => _http = v),
                ),
                FilterChip(
                  label: const Text('HTTPS SNI'),
                  selected: _https,
                  onSelected: (v) => setState(() => _https = v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '匹配方式',
              style: TextStyle(fontSize: 12, color: SemanticColors.muted(context)),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              children: [
                FilterChip(
                  label: const Text('含子域'),
                  selected: _matchMode == DomainMatchMode.loose,
                  onSelected: (_) => setState(() => _matchMode = DomainMatchMode.loose),
                ),
                FilterChip(
                  label: const Text('精准'),
                  selected: _matchMode == DomainMatchMode.exact,
                  onSelected: (_) => setState(() => _matchMode = DomainMatchMode.exact),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            if (!_dns && !_http && !_https) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('请至少勾选一个通道')),
              );
              return;
            }
            final name = DomainStringRules.normalize(_domain.text);
            if (!DomainStringRules.isValidDomain(name)) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('域名不合法')),
              );
              return;
            }
            Navigator.pop(
              context,
              DomainBlock(
                domain: name,
                note: _note.text.trim(),
                enabled: widget.existing.enabled,
                blockDns: _dns,
                blockHttp: _http,
                blockHttps: _https,
                matchMode: _matchMode,
                createdAt: widget.existing.createdAt,
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
