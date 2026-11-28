/// 运行日志独立页：默认暂停；动态时可看全量活动；完整展示每行内容。
library;

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

import '../../services/app_controller.dart';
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

class _LogsPageState extends State<LogsPage> {
  /// 动态跟随；默认暂停，便于查阅。
  bool _live = false;

  /// 实际渲染用的行副本（与 controller.logs 解耦，避免同引用不触发视觉更新）。
  List<String> _lines = const [];
  int _frozenLen = 0;
  DateTime? _lastUiAt;

  final ScrollController _scrollController = ScrollController();
  Timer? _pollTimer;

  AppController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _c.logTick.addListener(_onLogTick);
    // 默认暂停也要拉齐当前全文，避免空白。
    _pullFromController(scroll: false, force: true);
    _syncPollTimer();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _c.logRemoteCommands = false;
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
      if (widget.active) {
        _pullFromController(scroll: _live, force: true);
      }
      _syncPollTimer();
    }
  }

  void _onLogTick() {
    if (!mounted) return;
    if (_live) {
      _pullFromController(scroll: true);
    } else {
      setState(() {});
    }
  }

  void _updateHeartbeatFlag() {
    _c.logRemoteCommands = widget.active && _live;
  }

  /// 活跃且动态时 300ms 轮询，防止 notify 丢失导致 UI 停住。
  void _syncPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _updateHeartbeatFlag();
    if (!widget.active || !_live) return;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (!mounted || !_live) return;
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

  void _clear() {
    _c.clearLogs();
    setState(() {
      _lines = const [];
      _frozenLen = 0;
      _lastUiAt = DateTime.now();
    });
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
    final pending =
        (!_live && _c.logs.length > _frozenLen) ? _c.logs.length - _frozenLen : 0;

    final syncAt = _c.lastAutoRefreshAt;
    final sync = syncAt == null ? '' : ' · 同步 ${formatHms(syncAt)}';
    final stamp = _lastUiAt == null ? sync : ' · 刷新 ${formatHms(_lastUiAt!)}$sync';
    final String subtitle;
    if (_live) {
      subtitle = _lines.isEmpty
          ? '动态查看中 · 暂无记录$stamp'
          : '动态查看中 · 共 ${_lines.length} 条$stamp';
    } else if (_lines.isEmpty && pending == 0) {
      subtitle = '已暂停 · 暂无记录';
    } else if (pending > 0) {
      subtitle = '已暂停 · 显示 ${_lines.length} 条 · 后台新增 $pending 条';
    } else {
      subtitle = '已暂停 · 共 ${_lines.length} 条';
    }

    return Padding(
      padding: AppTokens.pagePadding,
      child: SectionCard(
        title: '运行日志',
        subtitle: subtitle,
        expand: true,
        padding: AppTokens.sectionPadding,
        actions: [
          StatusPill(
            label: _live ? '动态中' : '已暂停',
            color: _live ? SemanticColors.ok(context) : SemanticColors.muted(context),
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
            onPressed: _lines.isEmpty && _c.logs.isEmpty ? null : _clear,
            icon: const Icon(Icons.clear_all, size: 16),
            label: const Text('清空日志'),
          ),
        ],
        child: _LogViewport(
          lines: _flattenLogLines(_lines),
          controller: _scrollController,
        ),
      ),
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
