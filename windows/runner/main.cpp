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
  Win32Window::Size size(1280, 720);

  int requested_output = -1;
  for (const auto& arg : project.dart_entrypoint_arguments()) {
    if (arg.rfind("--output=", 0) == 0) {
      std::string val = arg.substr(9);
      if (val.rfind("DISPLAY-", 0) == 0) {
        val = val.substr(8);
        try {
          requested_output = std::stoi(val) - 1;
        } catch (...) {}
      } else {
        try {
          requested_output = std::stoi(val);
        } catch (...) {}
      }
    }
  }
  if (requested_output >= 0) {
    struct MonSearch {
      int target;
      int current;
      RECT rect;
      bool found;
    } search{requested_output, 0, {0, 0, 0, 0}, false};
    EnumDisplayMonitors(
        nullptr, nullptr,
        [](HMONITOR mon, HDC, LPRECT, LPARAM data) -> BOOL {
          auto* s = reinterpret_cast<MonSearch*>(data);
          if (s->current == s->target) {
            MONITORINFO mi{sizeof(mi)};
            if (GetMonitorInfo(mon, &mi)) {
              s->rect = mi.rcMonitor;
              s->found = true;
              return FALSE;
            }
          }
          s->current++;
          return TRUE;
        },
        reinterpret_cast<LPARAM>(&search));
    if (search.found) {
      origin = Win32Window::Point(search.rect.left, search.rect.top);
      size = Win32Window::Size(
          static_cast<unsigned int>(search.rect.right - search.rect.left),
          static_cast<unsigned int>(search.rect.bottom - search.rect.top));
    }
  }

  if (!window.Create(L"WhySignage Player", origin, size)) {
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
