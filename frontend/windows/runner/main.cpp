#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstdlib>
#include <memory>
#include <utility>

#include "flutter_window.h"
#include "graphics_guard.h"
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
  wenyao::ConfigureWindowsGraphics(project);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  auto window = std::make_unique<FlutterWindow>(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window->Create(L"文鳐", origin, size)) {
    wenyao::ConfigureWindowsGraphicsRetry(project);
    window = std::make_unique<FlutterWindow>(project);
    if (!window->Create(L"文鳐", origin, size)) {
      ::MessageBoxW(
          nullptr,
          L"文鳐无法初始化图形渲染界面，请检查显卡驱动状态或尝试重启系统后再启动。",
          L"文鳐", MB_OK | MB_ICONERROR);
      return EXIT_FAILURE;
    }
  }
  window->SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
