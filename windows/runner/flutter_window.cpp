#include "flutter_window.h"

#include <optional>

#include <flutter/encodable_value.h>

#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include "flutter/generated_plugin_registrant.h"

namespace {

// Brings a secondary window to the foreground and gives its Flutter view
// keyboard focus. This must run on the platform thread that created the
// window; the tray panel and the main window share that thread.
void ActivatePanelWindow(HWND window) {
  if (window == nullptr || !::IsWindow(window)) {
    return;
  }
  ::ShowWindow(window, SW_SHOW);
  ::SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
  ::SetForegroundWindow(window);
  ::SetActiveWindow(window);
  HWND view = ::FindWindowExW(window, nullptr, L"FLUTTERVIEW", nullptr);
  if (view != nullptr) {
    ::SetFocus(view);
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_hidden)
    : project_(project), start_hidden_(start_hidden) {}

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
  panel_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "opennote.window",
          &flutter::StandardMethodCodec::GetInstance());
  panel_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() != "activate") {
          result->NotImplemented();
          return;
        }
        int64_t handle = 0;
        const auto* arguments =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (arguments != nullptr) {
          auto it = arguments->find(flutter::EncodableValue("handle"));
          if (it != arguments->end()) {
            if (const auto* value = std::get_if<int64_t>(&it->second)) {
              handle = *value;
            } else if (const auto* value32 =
                           std::get_if<int32_t>(&it->second)) {
              handle = *value32;
            }
          }
        }
        HWND window =
            reinterpret_cast<HWND>(static_cast<intptr_t>(handle));
        if (handle == 0 || !::IsWindow(window)) {
          result->Error("bad-handle", "window handle is not valid");
          return;
        }
        ActivatePanelWindow(window);
        result->Success(flutter::EncodableValue(true));
      });
  // Tray panels use a secondary Flutter engine; register generated plugins
  // there too so window_manager and tray_manager work in the panel.
  DesktopMultiWindowSetWindowCreatedCallback([](void *controller) {
    auto *flutter_view_controller =
        reinterpret_cast<flutter::FlutterViewController *>(controller);
    auto *registry = flutter_view_controller->engine();
    RegisterPlugins(registry);
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    if (!start_hidden_) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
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
