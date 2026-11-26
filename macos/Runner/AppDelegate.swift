import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // 关闭窗口后继续在后台运行（自动刷新 / 自动应用不停）
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// 点击 Dock 图标时，若窗口已隐藏则重新显示。
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      showMainWindow()
    }
    return true
  }

  func showMainWindow() {
    let windows = NSApp.windows
    let target = windows.first(where: { $0 is MainFlutterWindow }) ?? windows.first
    guard let window = target else { return }
    window.makeKeyAndOrderFront(self)
    NSApp.activate(ignoringOtherApps: true)
  }
}
