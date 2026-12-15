/// 日志页：运行日志 + 本地命中日志（Tab 切换）。
library;

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
import '../../services/hit_log_history.dart';
import '../theme.dart';
import '../widgets/common.dart';

class LogsPage extends StatefulWidget {
  const LogsPage({
    super.key,
    required this.controller,
    this.active = false,
  });

  final AppController controller;

  /// 侧栏当前是否选中本页（IndexedStack 保活时用于进入时刷新冻结快照）。
  final bool active;

  @override
  State<LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends State<LogsPage> with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  /// 动态跟随；默认暂停，便于查阅。
  bool _live = false;

  /// 实际渲染用的行副本（与 controller.logs 解耦，避免同引用不触发视觉更新）。
  List<String> _lines = const [];
  int _frozenLen = 0;
  DateTime? _lastUiAt;

  final ScrollController _scrollController = ScrollController();
  Timer? _pollTimer;

  AppController get _c => widget.controller;
  bool get _onRunLog => _tabs.index == 0;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _tabs.addListener(_onTabChanged);
    _c.logTick.addListener(_onLogTick);
    // 默认暂停也要拉齐当前全文，避免空白。
    _pullFromController(scroll: false, force: true);
    _syncPollTimer();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _c.logRemoteCommands = false;
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _c.logTick.removeListener(_onLogTick);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LogsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.logTick.removeListener(_onLogTick);
      widget.controller.logTick.addListener(_onLogTick);
    }
    if (widget.active != oldWidget.active) {
      if (widget.active && _onRunLog) {
        _pullFromController(scroll: _live, force: true);
      }
      _syncPollTimer();
    }
  }

  void _onTabChanged() {
    if (!_tabs.indexIsChanging) {
      setState(() {});
      _syncPollTimer();
    }
  }

  void _onLogTick() {
    if (!mounted || !_onRunLog) return;
    if (_live) {
      _pullFromController(scroll: true);
    } else {
      setState(() {});
    }
  }

  void _updateHeartbeatFlag() {
    _c.logRemoteCommands = widget.active && _live && _onRunLog;
  }

  /// 活跃且动态时 300ms 轮询，防止 notify 丢失导致 UI 停住。
  void _syncPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _updateHeartbeatFlag();
    if (!widget.active || !_live || !_onRunLog) return;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (!mounted || !_live || !_onRunLog) return;
      final src = _c.logs;
      if (src.length != _lines.length ||
          (src.isNotEmpty && _lines.isNotEmpty && src.last != _lines.last)) {
        _pullFromController(scroll: true);
      } else {
        final at = _c.lastAutoRefreshAt;
        if (at != null && at != _lastUiAt) {
          setState(() => _lastUiAt = at);
        }
      }
    });
  }

  void _pullFromController({bool scroll = false, bool force = false}) {
    final src = _c.logs;
    final next = List<String>.from(src);
    final changed = force ||
        next.length != _lines.length ||
        (next.isNotEmpty && (_lines.isEmpty || next.last != _lines.last));
    if (!_live) {
      // 暂停：只在 force / 显式刷新时替换快照。
      if (!force) {
        if (mounted) setState(() {});
        return;
      }
    } else if (!changed) {
      if (scroll) _scrollToEnd();
      return;
    }
    setState(() {
      _lines = next;
      if (!_live) _frozenLen = next.length;
      _lastUiAt = DateTime.now();
    });
    if (scroll && _live) _scrollToEnd(force: force);
  }

  void _toggleLive() {
    final turningOn = !_live;
    setState(() {
      _live = turningOn;
      if (!turningOn) {
        _lines = List<String>.from(_c.logs);
        _frozenLen = _lines.length;
        _lastUiAt = DateTime.now();
      }
    });
    if (turningOn) {
      _pullFromController(scroll: true, force: true);
    }
    _syncPollTimer();
  }

  void _refreshFrozen() {
    setState(() {
      _lines = List<String>.from(_c.logs);
      _frozenLen = _lines.length;
      _lastUiAt = DateTime.now();
    });
  }

  void _clearRunLogs() {
    _c.clearLogs();
    setState(() {
      _lines = const [];
      _frozenLen = 0;
      _lastUiAt = DateTime.now();
    });
  }

  Future<void> _clearHitLogs() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空命中日志'),
        content: const Text('将删除本机已保存的命中记录，不影响封禁规则与运行日志。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _c.clearHitLogs();
  }

  /// 将一条日志里的换行拆成多行，避免长输出被挤在一行看不全。
  static List<String> _flattenLogLines(List<String> raw) {
    if (raw.isEmpty) return raw;
    final out = <String>[];
    for (final line in raw) {
      final parts = line.split('\n');
      out.addAll(parts);
    }
    return out;
  }

  void _scrollToEnd({bool force = false}) {
    void jump() {
      if (!mounted || !_scrollController.hasClients) return;
      final pos = _scrollController.position;
      if (!pos.hasContentDimensions) return;
      final target = pos.maxScrollExtent;
      if (target <= 0) return;
      if (!force && (pos.pixels - target).abs() < 2) return;
      try {
        _scrollController.jumpTo(target);
      } catch (_) {}
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      jump();
      WidgetsBinding.instance.addPostFrameCallback((_) => jump());
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_c.hitLogTick, _c.logTick]),
      builder: (context, _) {
        final onRun = _onRunLog;
        final hitCount = _c.hitLogs.length;
        final pending = (!onRun || _live)
            ? 0
            : (_c.logs.length > _frozenLen ? _c.logs.length - _frozenLen : 0);

        final syncAt = _c.lastAutoRefreshAt;
        final sync = syncAt == null ? '' : ' · 同步 ${formatHms(syncAt)}';
        final stamp =
            _lastUiAt == null ? sync : ' · 刷新 ${formatHms(_lastUiAt!)}$sync';

        final String? subtitle;
        final List<Widget> actions;
        if (onRun) {
          if (_live) {
            subtitle = _lines.isEmpty ? '暂无记录$stamp' : '共 ${_lines.length} 条$stamp';
          } else if (_lines.isEmpty && pending == 0) {
            subtitle = '暂无记录';
          } else if (pending > 0) {
            subtitle = '显示 ${_lines.length} 条 · 后台新增 $pending 条';
          } else {
            subtitle = '共 ${_lines.length} 条';
          }
          actions = [
            StatusPill(
              label: _live ? '动态中' : '已暂停',
              color: _live
                  ? SemanticColors.ok(context)
                  : SemanticColors.muted(context),
              icon: _live ? Icons.play_arrow : Icons.pause,
              dense: true,
            ),
            if (!_live && pending > 0)
              OutlinedButton.icon(
                onPressed: _refreshFrozen,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text('刷新 +$pending'),
              ),
            OutlinedButton.icon(
              onPressed: _toggleLive,
              icon: Icon(_live ? Icons.pause : Icons.play_arrow, size: 16),
              label: Text(_live ? '暂停' : '动态查看'),
            ),
            OutlinedButton.icon(
              onPressed: _lines.isEmpty && _c.logs.isEmpty ? null : _clearRunLogs,
              icon: const Icon(Icons.clear_all, size: 16),
              label: const Text('清空日志'),
            ),
          ];
        } else {
          subtitle = '本地保存 · 保留 ${HitLogHistory.keep.inDays} 天';
          actions = [
            OutlinedButton.icon(
              onPressed: hitCount == 0 ? null : _clearHitLogs,
              icon: const Icon(Icons.clear_all, size: 16),
              label: const Text('清空'),
            ),
          ];
        }

        return Padding(
          padding: AppTokens.pagePadding,
          child: SectionCard(
            title: '日志',
            subtitle: subtitle,
            expand: true,
            padding: AppTokens.sectionPadding,
            actions: actions,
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
                        const Tab(text: '运行日志'),
                        Tab(text: hitCount == 0 ? '命中日志' : '命中日志（$hitCount）'),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [
                      _LogViewport(
                        lines: _flattenLogLines(_lines),
                        controller: _scrollController,
                      ),
                      _HitLogPane(controller: _c, active: widget.active && !onRun),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HitLogPane extends StatelessWidget {
  const _HitLogPane({
    required this.controller,
    required this.active,
  });

  final AppController controller;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final entries = controller.hitLogs.recent();
    if (entries.isEmpty) {
      return const EmptyState(
        icon: Icons.notifications_none_outlined,
        title: '暂无命中记录',
        hint: '启用并重新应用/愈合封禁后，命中会记录来源/目的 IP。',
      );
    }
    return _HitLogList(entries: entries);
  }
}

class _HitLogList extends StatelessWidget {
  const _HitLogList({required this.entries});

  final List<HitLogEntry> entries;

  static const _mono = TextStyle(
    fontFamily: 'Menlo',
    fontFamilyFallback: ['Consolas', 'DejaVu Sans Mono', 'Courier New'],
    fontSize: 12.5,
  );

  static const _rowH = 30.0;
  static const _headH = 28.0;

  @override
  Widget build(BuildContext context) {
    final muted = SemanticColors.muted(context);
    final danger = SemanticColors.danger(context);
    final divider = Theme.of(context).dividerColor.withValues(alpha: 0.35);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 时间100 + 目标130 + 来源130 + 目的130 + 规则56 + 新增64 + 边距≈80；备注吃剩余。
        final noteW =
            flexColumnWidth(constraints.maxWidth, reserved: 690, min: 80, max: 1200);
        Widget cell(
          String text, {
          double? width,
          TextStyle? style,
          bool selectable = false,
          int flex = 0,
          TextAlign align = TextAlign.left,
        }) {
          final child = selectable
              ? SelectableText(
                  text,
                  maxLines: 1,
                  style: style ?? _mono,
                )
              : Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: align,
                  style: style ??
                      const TextStyle(fontSize: 12, height: 1.2),
                );
          if (width != null) {
            return SizedBox(width: width, child: child);
          }
          if (flex > 0) {
            return Expanded(flex: flex, child: child);
          }
          return child;
        }

        Widget row(HitLogEntry e) {
          final rule = e.ruleLabel;
          final note = e.note.trim();
          return SizedBox(
            height: _rowH,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  cell(
                    formatHitLogTime(e.at),
                    width: 100,
                    style: TextStyle(
                      fontSize: 12,
                      color: muted,
                      fontFamily: 'Menlo',
                    ),
                  ),
                  const SizedBox(width: 18),
                  cell(e.target, width: 130, selectable: true),
                  const SizedBox(width: 18),
                  cell(
                    e.srcIp.trim().isEmpty ? '—' : e.srcIp,
                    width: 130,
                    selectable: true,
                    style: _mono.copyWith(
                      color: e.srcIp.trim().isEmpty ? muted : null,
                    ),
                  ),
                  const SizedBox(width: 18),
                  cell(
                    e.dstIp.trim().isEmpty ? '—' : e.dstIp,
                    width: 130,
                    selectable: true,
                    style: _mono.copyWith(
                      color: e.dstIp.trim().isEmpty ? muted : null,
                    ),
                  ),
                  const SizedBox(width: 18),
                  cell(
                    rule.isEmpty ? '—' : rule,
                    width: 56,
                    style: TextStyle(
                      fontSize: 12,
                      color: rule.isEmpty ? muted : null,
                    ),
                  ),
                  const SizedBox(width: 18),
                  cell(
                    note.isEmpty ? '—' : note,
                    width: noteW,
                    style: TextStyle(
                      fontSize: 12,
                      color: note.isEmpty ? muted : null,
                    ),
                  ),
                  const SizedBox(width: 18),
                  SizedBox(
                    width: 64,
                    child: Text(
                      '+${e.delta}',
                      maxLines: 1,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: danger,
                        fontFamily: 'Menlo',
                        fontFamilyFallback: const ['Consolas', 'Courier New'],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _headH,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: DefaultTextStyle(
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: muted,
                  ),
                  child: const Row(
                    children: [
                      SizedBox(width: 100, child: Text('时间')),
                      SizedBox(width: 18),
                      SizedBox(width: 130, child: Text('目标')),
                      SizedBox(width: 18),
                      SizedBox(width: 130, child: Text('来源 IP')),
                      SizedBox(width: 18),
                      SizedBox(width: 130, child: Text('目的 IP')),
                      SizedBox(width: 18),
                      SizedBox(width: 56, child: Text('规则')),
                      SizedBox(width: 18),
                      Expanded(child: Text('备注')),
                      SizedBox(width: 18),
                      SizedBox(
                        width: 64,
                        child: Text('新增', textAlign: TextAlign.right),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: divider),
            Expanded(
              child: ListView.builder(
                itemExtent: _rowH,
                itemCount: entries.length,
                itemBuilder: (context, i) => row(entries[i]),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 按行 ListView：固定高度视口 + 可滚动；完整展示内容（可换行）。
class _LogViewport extends StatelessWidget {
  const _LogViewport({
    required this.lines,
    required this.controller,
  });

  final List<String> lines;
  final ScrollController controller;

  static const _mono = TextStyle(
    fontFamily: 'Menlo',
    fontFamilyFallback: ['Consolas', 'DejaVu Sans Mono', 'Courier New'],
    fontSize: 12,
    height: 1.55,
  );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = Theme.of(context).colorScheme.onSurface;
    final style = _mono.copyWith(color: color);

    return SizedBox.expand(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0C0F13) : const Color(0xFFF5F6F8),
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          border: Border.all(color: SemanticColors.border(context)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          child: ScrollConfiguration(
            behavior: const _LogScrollBehavior(),
            child: Scrollbar(
              controller: controller,
              thumbVisibility: true,
              child: SelectionArea(
                child: ListView.builder(
                  controller: controller,
                  primary: false,
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                  itemCount: lines.isEmpty ? 1 : lines.length,
                  itemBuilder: (context, index) {
                    if (lines.isEmpty) {
                      return Text('（暂无日志）', style: style);
                    }
                    return Text(
                      lines[index],
                      style: style,
                      softWrap: true,
                      overflow: TextOverflow.visible,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 桌面端强制接受触控板/鼠标滚轮。
class _LogScrollBehavior extends MaterialScrollBehavior {
  const _LogScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}
