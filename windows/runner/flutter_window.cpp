#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetThreadExecutionState(ES_CONTINUOUS | ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED);

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "whysignage/window_control",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const std::string& method = call.method_name();
        if (method == "getDisplayInfo") {
          HWND hwnd = GetHandle();
          HMONITOR mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
          MONITORINFOEXW mi{};
          mi.cbSize = sizeof(mi);
          int width = 1920;
          int height = 1080;
          if (GetMonitorInfoW(mon, &mi)) {
            width = mi.rcMonitor.right - mi.rcMonitor.left;
            height = mi.rcMonitor.bottom - mi.rcMonitor.top;
          }
          std::string res = std::to_string(width) + "x" + std::to_string(height);
          flutter::EncodableMap info;
          info[flutter::EncodableValue("width")] = flutter::EncodableValue(width);
          info[flutter::EncodableValue("height")] = flutter::EncodableValue(height);
          info[flutter::EncodableValue("scale")] = flutter::EncodableValue(1.0);
          info[flutter::EncodableValue("resolution")] = flutter::EncodableValue(res);
          result->Success(flutter::EncodableValue(info));
          return;
        }
        if (method == "getDisplayOutputs") {
          flutter::EncodableList outputs;
          int index = 0;
          struct EnumCtx {
            flutter::EncodableList* list;
            int* idx;
          } ctx{&outputs, &index};
          EnumDisplayMonitors(
              nullptr, nullptr,
              [](HMONITOR mon, HDC, LPRECT, LPARAM data) -> BOOL {
                auto* ctx = reinterpret_cast<EnumCtx*>(data);
                MONITORINFOEXW mi{};
                mi.cbSize = sizeof(mi);
                if (GetMonitorInfoW(mon, &mi)) {
                  int w = mi.rcMonitor.right - mi.rcMonitor.left;
                  int h = mi.rcMonitor.bottom - mi.rcMonitor.top;
                  std::string port = "DISPLAY-" + std::to_string((*ctx->idx) + 1);
                  std::string res = std::to_string(w) + "x" + std::to_string(h);
                  flutter::EncodableMap entry;
                  entry[flutter::EncodableValue("output_port")] = flutter::EncodableValue(port);
                  entry[flutter::EncodableValue("connected")] = flutter::EncodableValue(true);
                  entry[flutter::EncodableValue("primary")] =
                      flutter::EncodableValue((mi.dwFlags & MONITORINFOF_PRIMARY) != 0);
                  entry[flutter::EncodableValue("width")] = flutter::EncodableValue(w);
                  entry[flutter::EncodableValue("height")] = flutter::EncodableValue(h);
                  entry[flutter::EncodableValue("detected_resolution")] =
                      flutter::EncodableValue(res);
                  ctx->list->push_back(flutter::EncodableValue(entry));
                  (*ctx->idx)++;
                }
                return TRUE;
              },
              reinterpret_cast<LPARAM>(&ctx));
          result->Success(flutter::EncodableValue(outputs));
          return;
        }
        if (method == "setWindowMode") {
          bool fullscreen = false;
          bool always_on_top = false;
          bool kiosk_mode = false;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto getBool = [&](const char* key) {
              auto it = args->find(flutter::EncodableValue(key));
              if (it != args->end()) {
                if (const auto* b = std::get_if<bool>(&it->second)) return *b;
              }
              return false;
            };
            fullscreen = getBool("fullscreen");
            always_on_top = getBool("always_on_top");
            kiosk_mode = getBool("kiosk_mode");
          }
          HWND hwnd = GetHandle();
          bool want_fs = fullscreen || kiosk_mode;
          if (want_fs && !is_fullscreen_) {
            saved_style_ = GetWindowLong(hwnd, GWL_STYLE);
            GetWindowRect(hwnd, &saved_rect_);
            SetWindowLong(hwnd, GWL_STYLE, saved_style_ & ~WS_OVERLAPPEDWINDOW);
            MONITORINFO mi{sizeof(mi)};
            GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi);
            SetWindowPos(hwnd, (always_on_top || kiosk_mode) ? HWND_TOPMOST : HWND_TOP,
                         mi.rcMonitor.left, mi.rcMonitor.top,
                         mi.rcMonitor.right - mi.rcMonitor.left,
                         mi.rcMonitor.bottom - mi.rcMonitor.top,
                         SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
            is_fullscreen_ = true;
          } else if (!want_fs && is_fullscreen_) {
            SetWindowLong(hwnd, GWL_STYLE, saved_style_ ? saved_style_ : WS_OVERLAPPEDWINDOW);
            SetWindowPos(hwnd, always_on_top ? HWND_TOPMOST : HWND_NOTOPMOST,
                         saved_rect_.left, saved_rect_.top,
                         saved_rect_.right - saved_rect_.left,
                         saved_rect_.bottom - saved_rect_.top,
                         SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
            is_fullscreen_ = false;
          } else {
            SetWindowPos(hwnd, (always_on_top || kiosk_mode) ? HWND_TOPMOST : HWND_NOTOPMOST,
                         0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }
        if (method == "setCursorVisible") {
          bool visible = true;
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = args->find(flutter::EncodableValue("visible"));
            if (it != args->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) visible = *b;
            }
          }
          if (visible) {
            while (ShowCursor(TRUE) < 0) {}
          } else {
            while (ShowCursor(FALSE) >= 0) {}
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }
        result->NotImplemented();
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  SetThreadExecutionState(ES_CONTINUOUS);
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
