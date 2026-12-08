import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private var windowChannel: FlutterMethodChannel?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // 默认以足够宽的尺寸打开，保证封禁表格与说明文字完整显示
    let minSize = NSSize(width: 1100, height: 700)
    let defaultSize = NSSize(width: 1360, height: 860)
    self.setContentSize(defaultSize)
    self.minSize = minSize
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    setupWindowChannel(flutterViewController)

    // 点关闭：隐藏到后台，不退出进程
    self.delegate = self

    super.awakeFromNib()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    orderOut(nil)
    return false
  }

  /// 供 Dart 侧在点击系统通知后唤回主窗口。
  private func setupWindowChannel(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "xiaomi_router_firewall/window",
      binaryMessenger: controller.engine.binaryMessenger
    )
    windowChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "bringToFront":
        self?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
