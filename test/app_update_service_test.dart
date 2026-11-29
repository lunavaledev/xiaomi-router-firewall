import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/app_update_service.dart';

void main() {
  group('版本比较', () {
    test('忽略 v 前缀与 build 号', () {
      expect(AppUpdateService.compareVersions('v1.1.0', '1.0.0'), greaterThan(0));
      expect(AppUpdateService.compareVersions('1.0.0+2', '1.0.0+1'), 0);
      expect(AppUpdateService.compareVersions('1.0.0', '1.1.0'), lessThan(0));
      expect(AppUpdateService.normalizeVersion('v1.2.3+4'), '1.2.3');
    });
  });

  group('Release 解析与安装包选择', () {
    test('parseReleaseJson 读取 tag 与 assets', () {
      final parsed = AppUpdateService.parseReleaseJson({
        'tag_name': 'v1.1.0',
        'name': '1.1.0',
        'body': 'notes',
        'html_url': 'https://github.com/lunavaledev/xiaomi-router-firewall/releases/tag/v1.1.0',
        'assets': [
          {
            'name': 'XiaomiRouterFirewall-Setup-x64.exe',
            'browser_download_url': 'https://example.com/a.exe',
            'size': 10,
          },
          {
            'name': 'XiaomiRouterFirewall-macos-arm64.dmg',
            'browser_download_url': 'https://example.com/a.dmg',
            'size': 11,
          },
          {
            'name': 'XiaomiRouterFirewall_1.1.0_amd64.deb',
            'browser_download_url': 'https://example.com/a.deb',
            'size': 12,
          },
        ],
      });
      expect(parsed.version, '1.1.0');
      expect(parsed.assets.length, 3);
      expect(
        AppUpdateService.pickAssetFor('windows', parsed.assets)?.name.endsWith('.exe'),
        isTrue,
      );
      expect(
        AppUpdateService.pickAssetFor('macos', parsed.assets)?.name.endsWith('.dmg'),
        isTrue,
      );
      expect(
        AppUpdateService.pickAssetFor('linux', parsed.assets)?.name.endsWith('.deb'),
        isTrue,
      );
    });
  });
}
