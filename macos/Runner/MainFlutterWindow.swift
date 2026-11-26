import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: NSWindow, NSWindowDelegate, UNUserNotificationCenterDelegate {
  private var notificationChannel: FlutterMethodChannel?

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
    setupNotifications(flutterViewController)

    // 点关闭：隐藏到后台，不退出进程
    self.delegate = self

    super.awakeFromNib()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    orderOut(nil)
    return false
  }

  private func setupNotifications(_ controller: FlutterViewController) {
    let center = UNUserNotificationCenter.current()
    center.delegate = self

    let channel = FlutterMethodChannel(
      name: "xiaomi_router_firewall/notifications",
      binaryMessenger: controller.engine.binaryMessenger
    )
    notificationChannel = channel

    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "requestPermission":
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
          DispatchQueue.main.async {
            if let error = error {
              result(FlutterError(code: "permission", message: error.localizedDescription, details: nil))
            } else {
              result(granted)
            }
          }
        }
      case "show":
        guard let args = call.arguments as? [String: Any],
              let title = args["title"] as? String,
              let body = args["body"] as? String else {
          result(FlutterError(code: "bad_args", message: "title/body required", details: nil))
          return
        }
        let id = (args["id"] as? String) ?? UUID().uuidString
        self?.deliverNotification(id: id, title: title, body: body, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func deliverNotification(
    id: String,
    title: String,
    body: String,
    result: @escaping FlutterResult
  ) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default

    let request = UNNotificationRequest(
      identifier: id,
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request) { error in
      DispatchQueue.main.async {
        if let error = error {
          result(FlutterError(code: "notify", message: error.localizedDescription, details: nil))
        } else {
          result(true)
        }
      }
    }
  }

  /// 前台也弹出横幅（后台命中时窗口可能隐藏，前台时也需要可见提醒）。
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .sound, .list])
    } else {
      completionHandler([.alert, .sound])
    }
  }

  /// 点击通知时把主窗口唤回前台。
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    completionHandler()
  }
}
