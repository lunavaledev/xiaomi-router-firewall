/// ARP / 接口页：邻居表按类别筛选、网口地址与局域网在线设备数。
library;

import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import '../../services/app_controller.dart';
import '../../services/firewall_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ArpPage extends StatefulWidget {
  const ArpPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<ArpPage> createState() => _ArpPageState();
}

class _ArpPageState extends State<ArpPage> {
  /// null = 全部。
  ArpZone? _zone;

  AppController get controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller.sessionTick,
        controller.snapshotTick,
      ]),
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = controller;
    final snap = c.snapshot;
    final muted = SemanticColors.muted(context);
    final arp = snap?.arpTable.trim() ?? '';
    final ifaces = snap?.interfaces.trim() ?? '';
    final neighbors = FirewallService.parseArpNeighbors(arp);
    final filtered = _zone == null ? neighbors : neighbors.where((n) => n.zone == _zone).toList();

    int countOf(ArpZone z) => neighbors.where((n) => n.zone == z).length;

    return Padding(
      padding: AppTokens.pagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionCard(
            title: '在线设备',
            subtitle: c.connected
                ? (arp.isEmpty ? '读取中…' : null)
                : '未连接',
            child: !c.connected
                ? const EmptyState(
                    icon: Icons.devices_outlined,
                    title: '尚未连接路由器',
                    hint: '连接路由器后显示。',
                  )
                : Row(
                    children: [
                      StatusPill(
                        label: arp.isEmpty ? '读取中' : '${c.onlineDeviceCount} 台在线',
                        color: arp.isEmpty
                            ? SemanticColors.muted(context)
                            : SemanticColors.info(context),
                        icon: Icons.devices_outlined,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          arp.isEmpty
                              ? '等待邻居表…'
                              : '${formatYmdHms(snap!.takenAt)} · ${neighbors.length} 条',
                          style: TextStyle(fontSize: 12.5, color: muted),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final bodyH = (constraints.maxHeight - 56).clamp(160.0, 4000.0);
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: SectionCard(
                        title: 'ARP / 邻居表',
                        padding: AppTokens.sectionPadding,
                        actions: [
                          if (c.connected && neighbors.isNotEmpty)
                            Text(
                              _zone == null ? '全部 ${neighbors.length}' : '${_zone!.label} ${filtered.length}',
                              style: TextStyle(fontSize: 12, color: muted, fontWeight: FontWeight.w600),
                            ),
                        ],
                        child: !c.connected
                            ? SizedBox(
                                height: bodyH,
                                child: const Center(
                                  child: EmptyState(
                                    icon: Icons.lan_outlined,
                                    title: '暂无 ARP 数据',
                                  ),
                                ),
                              )
                            : SizedBox(
                                height: bodyH,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: [
                                          _ZoneChip(
                                            label: '全部 ${neighbors.length}',
                                            selected: _zone == null,
                                            onSelected: () => setState(() => _zone = null),
                                          ),
                                          const SizedBox(width: 6),
                                          for (final z in ArpZone.values) ...[
                                            _ZoneChip(
                                              label: '${z.label} ${countOf(z)}',
                                              selected: _zone == z,
                                              onSelected: () => setState(() => _zone = z),
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Expanded(
                                      child: arp.isEmpty
                                          ? Center(
                                              child: Text(
                                                '（暂无邻居表）',
                                                style: TextStyle(color: muted, fontSize: 13),
                                              ),
                                            )
                                          : filtered.isEmpty
                                              ? Center(
                                                  child: EmptyState(
                                                    icon: Icons.filter_alt_off_outlined,
                                                    title: '该类别暂无条目',
                                                    hint: '当前类别无条目。',
                                                  ),
                                                )
                                              : _NeighborTable(entries: filtered),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: SectionCard(
                        title: '接口与地址',
                        padding: AppTokens.sectionPadding,
                        child: !c.connected
                            ? SizedBox(
                                height: bodyH,
                                child: const Center(
                                  child: EmptyState(
                                    icon: Icons.settings_ethernet_outlined,
                                    title: '暂无接口数据',
                                  ),
                                ),
                              )
                            : MonoBlock(
                                ifaces.isEmpty ? '（暂无接口信息）' : ifaces,
                                maxHeight: bodyH,
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ZoneChip extends StatelessWidget {
  const _ZoneChip({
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

class _NeighborTable extends StatelessWidget {
  const _NeighborTable({required this.entries});

  final List<ArpNeighbor> entries;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    return StretchWidth(
      builder: (context, avail) {
        final ipW = flexColumnWidth(avail, reserved: 420, min: 120, max: 220);
        final macW = flexColumnWidth(avail, reserved: 360, min: 140, max: 200);
        return DataTable(
          headingRowHeight: 36,
          dataRowMinHeight: 34,
          dataRowMaxHeight: 42,
          columnSpacing: 18,
          horizontalMargin: 8,
          columns: [
            DataColumn(label: Text('IP', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
            DataColumn(label: Text('MAC', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
            DataColumn(label: Text('网口', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
            DataColumn(label: Text('状态', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
            DataColumn(label: Text('类别', style: TextStyle(color: muted, fontWeight: FontWeight.w700))),
          ],
          rows: [
            for (final n in entries)
              DataRow(
                cells: [
                  DataCell(_Mono(n.ip, width: ipW)),
                  DataCell(_Mono(n.mac.isEmpty ? '—' : n.mac, width: macW)),
                  DataCell(_Mono(n.iface.isEmpty ? '—' : n.iface)),
                  DataCell(_StatePill(state: n.state, failed: n.zone == ArpZone.failed)),
                  DataCell(_ZonePill(zone: n.zone)),
                ],
              ),
          ],
        );
      },
    );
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

class _StatePill extends StatelessWidget {
  const _StatePill({required this.state, required this.failed});

  final String state;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final color = failed
        ? SemanticColors.warn(context)
        : state == 'REACHABLE' || state == 'PERMANENT'
            ? SemanticColors.ok(context)
            : SemanticColors.info(context);
    return StatusPill(label: state, color: color, dense: true);
  }
}

class _ZonePill extends StatelessWidget {
  const _ZonePill({required this.zone});

  final ArpZone zone;

  @override
  Widget build(BuildContext context) {
    final color = switch (zone) {
      ArpZone.lan => SemanticColors.ok(context),
      ArpZone.wan => SemanticColors.info(context),
      ArpZone.failed => SemanticColors.warn(context),
      ArpZone.other => SemanticColors.muted(context),
    };
    return StatusPill(label: zone.label, color: color, dense: true);
  }
}
