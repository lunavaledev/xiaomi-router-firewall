import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';

import 'services/app_controller.dart';
import 'services/state_store.dart';
import 'ui/home_shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = StateStore();
  final controller = AppController(store);
  await controller.init();
  runApp(RouterFirewallApp(controller: controller, store: store));
}

class RouterFirewallApp extends StatefulWidget {
  const RouterFirewallApp({
    super.key,
    required this.controller,
    required this.store,
  });

  final AppController controller;
  final StateStore store;

  @override
  State<RouterFirewallApp> createState() => _RouterFirewallAppState();
}

class _RouterFirewallAppState extends State<RouterFirewallApp> {
  ThemeMode _mode = ThemeMode.light;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    widget.store.loadTheme().then((v) {
      if (!mounted) return;
      setState(() => _mode = switch (v) {
            'dark' => ThemeMode.dark,
            'light' => ThemeMode.light,
            _ => ThemeMode.system,
          });
    });
    _lifecycle = AppLifecycleListener(
      onResume: () => widget.controller.setUiAttentive(true),
      onShow: () => widget.controller.setUiAttentive(true),
      onInactive: () => widget.controller.setUiAttentive(false),
      onHide: () => widget.controller.setUiAttentive(false),
      onPause: () => widget.controller.setUiAttentive(false),
      onExitRequested: () async {
        await widget.controller.persistForShutdown();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    unawaited(widget.controller.persistForShutdown());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isWindows = Platform.isWindows;
    return MaterialApp(
      title: 'Xiaomi Firewall Manager',
      debugShowCheckedModeBanner: false,
      themeMode: _mode,
      theme: AppTheme.applyFallback(AppTheme.light(), isWindows),
      darkTheme: AppTheme.applyFallback(AppTheme.dark(), isWindows),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: 1.0,
        maxScaleFactor: 1.25,
        child: child ?? const SizedBox.shrink(),
      ),
      home: HomeShell(controller: widget.controller),
    );
  }
}
