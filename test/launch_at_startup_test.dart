import 'package:flutter_test/flutter_test.dart';
import 'package:xiaomi_router_firewall/services/launch_at_startup.dart';

void main() {
  test('macOS plist opens the .app bundle at login', () {
    final plist = LaunchAtStartup.buildMacLaunchAgentPlist(
      label: 'com.example.autostart',
      appBundlePath: '/Applications/A & B.app',
    );
    expect(plist, contains('<string>com.example.autostart</string>'));
    expect(plist, contains('<string>/usr/bin/open</string>'));
    expect(plist, contains('<string>/Applications/A &amp; B.app</string>'));
    expect(plist, contains('<key>RunAtLoad</key>\n  <true/>'));
  });

  test('macOS plist runs a bare executable directly', () {
    final plist = LaunchAtStartup.buildMacLaunchAgentPlist(
      label: 'x',
      appBundlePath: '/opt/bin/app',
    );
    expect(plist, isNot(contains('/usr/bin/open')));
    expect(plist, contains('<string>/opt/bin/app</string>'));
  });

  test('Linux desktop entry quotes the executable', () {
    final entry = LaunchAtStartup.buildLinuxDesktopEntry(
      name: 'Xiaomi Firewall Manager',
      executable: r'/opt/my app/run$x',
    );
    expect(entry, startsWith('[Desktop Entry]\n'));
    expect(entry, contains('Name=Xiaomi Firewall Manager\n'));
    expect(entry, contains(r'Exec="/opt/my app/run\$x"'));
    expect(entry, contains('X-GNOME-Autostart-enabled=true'));
  });
}
