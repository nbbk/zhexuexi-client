import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    // 0.1.77 macOS 第一批：默认窗口与 Windows 同口径 480×920 竖屏
    // （手机比例，首页不用滚）；只定启动尺寸与最小尺寸，自由拉伸保留。
    // 高度超过屏幕可用区时夹到屏幕高（菜单栏/Dock 之外）。
    let screenHeight = NSScreen.main?.visibleFrame.height ?? 920
    let height = min(920, screenHeight)
    self.contentViewController = flutterViewController
    self.setContentSize(NSSize(width: 480, height: height))
    self.minSize = NSSize(width: 400, height: 640)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
