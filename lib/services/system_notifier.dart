/// macOS 系统通知封装（MethodChannel → UNUserNotificationCenter）。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'hit_monitor.dart';

class SystemNotifier {
  SystemNotifier({
    MethodChannel? channel,
  }) : _channel = channel ??
            const MethodChannel('xiaomi_router_firewall/notifications');

  final MethodChannel _channel;
  bool _permissionAsked = false;
  bool _permissionGranted = false;

  bool get isSupported => !kIsWeb && Platform.isMacOS;

  Future<bool> ensurePermission() async {
    if (!isSupported) return false;
    if (_permissionAsked) return _permissionGranted;
    _permissionAsked = true;
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      _permissionGranted = granted ?? false;
    } catch (e) {
      debugPrint('[NOTIFY] 请求通知权限失败：$e');
      _permissionGranted = false;
    }
    return _permissionGranted;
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
      await _channel.invokeMethod<bool>('show', {
        'title': title,
        'body': body,
        'id': ?id,
      });
    } catch (e) {
      debugPrint('[NOTIFY] 发送失败：$e');
    }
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
