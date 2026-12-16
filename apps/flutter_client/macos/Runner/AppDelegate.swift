import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // 0.1.87 状态栏口径：点窗口 ❌ 只关窗口挂后台继续运行
  // （状态栏图标在、代理不断）；真退出走状态栏菜单「退出」
  // 或 Dock 右键退出。
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // 窗口关掉挂后台时点 Dock 图标：把主窗口带回来。
  override func applicationShouldHandleReopen(
    _ sender: NSApplication, hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      // Dock 隐藏（accessory）时从启动台/Finder 重新打开也
      // 要恢复 regular，不然窗口回来了 Dock 图标还藏着。
      sender.setActivationPolicy(.regular)
      sender.windows.first?.makeKeyAndOrderFront(nil)
    }
    return true
  }

  // 0.1.89 关窗隐藏 Dock 图标：Dart 侧设置开着时，窗口
  // 藏到后台切 accessory（只留状态栏图标），打开面板恢复
  // regular。通道只认 accessory/regular 两个固定值。
  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    if let controller = mainFlutterWindow?.contentViewController as? FlutterViewController {
      let channel = FlutterMethodChannel(
        name: "com.zhexuexi.client/window_policy",
        binaryMessenger: controller.engine.binaryMessenger)
      channel.setMethodCallHandler { call, result in
        guard call.method == "setActivationPolicy",
          let value = call.arguments as? String
        else {
          result(FlutterMethodNotImplemented)
          return
        }
        switch value {
        case "accessory":
          NSApp.setActivationPolicy(.accessory)
          result(nil)
        case "regular":
          NSApp.setActivationPolicy(.regular)
          NSApp.activate(ignoringOtherApps: true)
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
