/// 系统通知封装（macOS / Windows 均使用 flutter_local_notifications）。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'hit_monitor.dart';

class SystemNotifier {
  SystemNotifier({
    FlutterLocalNotificationsPlugin? plugin,
    MethodChannel? windowChannel,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _windowChannel = windowChannel ??
            const MethodChannel('xiaomi_router_firewall/window');

  final FlutterLocalNotificationsPlugin _plugin;
  final MethodChannel _windowChannel;

  bool _permissionAsked = false;
  bool _permissionGranted = false;
  int _notifySeq = 0;

  /// Windows Toast 用的稳定 AppUserModelID / 激活 GUID（勿随意改）。
  static const _windowsAppName = 'Xiaomi Firewall Manager';
  static const _windowsAumid = 'Xiaomi.RouterFirewall.Manager';
  static const _windowsGuid = '8f2a1b0c-9d3e-4f5a-8b7c-6d5e4f3a2b1c';

  static const _details = NotificationDetails(
    macOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBanner: true,
      presentList: true,
      presentSound: true,
    ),
    windows: WindowsNotificationDetails(),
  );

  bool get isSupported =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows);

  Future<bool> ensurePermission() async {
    if (!isSupported) return false;
    if (_permissionAsked) return _permissionGranted;
    _permissionAsked = true;
    try {
      final ok = await _plugin.initialize(
        settings: const InitializationSettings(
          macOS: DarwinInitializationSettings(
            // 权限在下方显式申请，避免初始化时抢弹框时机不可控
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
            defaultPresentAlert: true,
            defaultPresentBanner: true,
            defaultPresentList: true,
            defaultPresentSound: true,
          ),
          windows: WindowsInitializationSettings(
            appName: _windowsAppName,
            appUserModelId: _windowsAumid,
            guid: _windowsGuid,
          ),
        ),
        onDidReceiveNotificationResponse: _onNotificationResponse,
      );
      if (ok != true && !Platform.isWindows) {
        _permissionGranted = false;
        return false;
      }
      if (Platform.isMacOS) {
        final mac = _plugin
            .resolvePlatformSpecificImplementation<
                MacOSFlutterLocalNotificationsPlugin>();
        final granted = await mac?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        _permissionGranted = granted ?? false;
      } else {
        // Windows 桌面 Toast 无系统权限弹窗；初始化成功即可发。
        _permissionGranted = true;
      }
    } catch (e) {
      debugPrint('[NOTIFY] 请求通知权限失败：$e');
      _permissionGranted = false;
    }
    return _permissionGranted;
  }

  void _onNotificationResponse(NotificationResponse response) {
    // 点击通知时把可能隐藏的主窗口唤回（macOS 点关闭会 orderOut）。
    if (!Platform.isMacOS) return;
    _windowChannel.invokeMethod<void>('bringToFront').then(
      (_) {},
      onError: (Object e, StackTrace _) {
        debugPrint('[NOTIFY] bringToFront 失败：$e');
      },
    );
  }

  Future<void> show({
    required String title,
    required String body,
    String? id,
  }) async {
    if (!isSupported) return;
    final ok = await ensurePermission();
    if (!ok) return;
    try {
      await _plugin.show(
        id: _nextId(id),
        title: title,
        body: body,
        notificationDetails: _details,
      );
    } catch (e) {
      debugPrint('[NOTIFY] 发送失败：$e');
    }
  }

  int _nextId(String? id) {
    if (id == null || id.isEmpty) {
      _notifySeq = (_notifySeq + 1) & 0x7fffffff;
      return _notifySeq;
    }
    return id.hashCode & 0x7fffffff;
  }

  Future<void> showHitAlerts(List<HitAlert> alerts) async {
    if (alerts.isEmpty) return;
    for (final a in alerts) {
      await show(
        title: '封禁命中',
        body: a.body,
        id: 'hit-${a.ip}-${DateTime.now().millisecondsSinceEpoch}',
      );
    }
  }
}
