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
      sender.windows.first?.makeKeyAndOrderFront(nil)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
