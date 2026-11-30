#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  // 0.1.27：默认竖屏 480×920（手机比例），不用 1280×720 横屏：
  // 首页在 480 宽下约 800 逻辑像素高（公告卡 72＋大开关
  // min(480/3, powerButtonMaxSize 180)=160＋节点卡 72＋流量格 2×102＋
  // 模式切换约 48＋边距/AppBar/底部导航），920 高能在 100% 下完整
  // 显示首页、不用滚；只改启动默认尺寸，不加任何最小/最大尺寸限制，
  // 手动自由拉伸长宽的功能原样保留（runner 里本来就没有
  // WM_GETMINMAXINFO 限制）。真机效果由用户验。
  Win32Window::Size size(480, 920);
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
