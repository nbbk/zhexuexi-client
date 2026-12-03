#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <algorithm>
#include <string>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 0.1.39：更新脚本拉起新版时带 --no-console（见
  // windows_self_update.dart）：别挂到更新脚本的控制台上——挂上去
  // 之后控制台一关，CTRL_CLOSE_EVENT 会把客户端一起杀掉（0.1.38
  // 真机实证：更新后留下一个黑窗口，关掉它客户端也跟着关）。
  // 标记从传给 Dart 的参数里去掉，Dart 层看不到它；正常启动
  // （双击、flutter run、从终端跑）不带标记，行为不变。
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  bool no_console = false;
  command_line_arguments.erase(
      std::remove_if(
          command_line_arguments.begin(), command_line_arguments.end(),
          [&no_console](const std::string& arg) {
            if (arg == "--no-console") {
              no_console = true;
              return true;
            }
            return false;
          }),
      command_line_arguments.end());
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!no_console && !::AttachConsole(ATTACH_PARENT_PROCESS) &&
      ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // 0.1.27：默认竖屏 480×920（手机比例），不用 1280×720 横屏：
  // 首页在 480 宽下约 800 逻辑像素高（公告卡 72＋大开关
  // min(480/3, powerButtonMaxSize 180)=160＋节点卡 72＋流量格 2×102＋
  // 模式切换约 48＋边距/AppBar/底部导航），920 高能在 100% 下完整
  // 显示首页、不用滚；只改启动默认尺寸，不加任何最小/最大尺寸限制，
  // 手动自由拉伸长宽的功能原样保留（runner 里本来就没有
  // WM_GETMINMAXINFO 限制）。真机效果由用户验。
  Win32Window::Size size(480, 920);
  // 0.1.29：启动默认位置改主屏居中（原来 origin(10, 10) 写死在
  // 左上角，每次启动都在左上角）。在 C++ 建窗口时算好居中 origin
  // 再传，不等 Dart 起来再调 center（会闪一下从左上跳到中间）。
  // Win32Window::Create 按原点所在显示器的 DPI 把 origin/size 从
  // 逻辑像素缩放到物理像素，这里按同一套口径算：主屏物理尺寸
  // （GetSystemMetrics，PerMonitorV2 下是物理像素）除以系统 DPI
  // （GetDpiForSystem，主屏 DPI）得到逻辑尺寸，再居中；居中后的
  // 原点落在主屏上，Create 仍取主屏 DPI 缩放，口径一致。多显示器
  // 只居中到主屏。窗口 920 高、屏幕矮时 y 会算出负数，夹到 0
  // （顶到屏幕上沿，不藏到屏幕外）；x 同理夹到 0。只改启动默认
  // 位置，不碰尺寸（480×920 不变）、不加最小/最大尺寸限制，
  // 手动拉伸与拖动位置不受影响；托盘“显示窗口”只显示、不重定位。
  const double scale_factor = ::GetDpiForSystem() / 96.0;
  const int screen_width =
      static_cast<int>(::GetSystemMetrics(SM_CXSCREEN) / scale_factor);
  const int screen_height =
      static_cast<int>(::GetSystemMetrics(SM_CYSCREEN) / scale_factor);
  const int origin_x = (screen_width - size.width) / 2;
  const int origin_y = (screen_height - size.height) / 2;
  Win32Window::Point origin(origin_x < 0 ? 0 : origin_x,
                            origin_y < 0 ? 0 : origin_y);
  // 0.1.19：原生窗口标题＝品牌名（/utf-8 见 windows/CMakeLists.txt，
  // 否则 en-US 环境的 MSVC 会把中文按本地代码页误解码）。
  if (!window.Create(L"哲学系", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
