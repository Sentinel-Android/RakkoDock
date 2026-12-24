#include "flutter_window.h"

#include <optional>
#include <shellapi.h>
#include <string>
#include <variant>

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

  brand_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "dev.aditusan/brand",
      &flutter::StandardMethodCodec::GetInstance());
  brand_channel_->SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() != "open") {
      result->NotImplemented();
      return;
    }
    const auto* arg = call.arguments();
    const auto* url = arg ? std::get_if<std::string>(arg) : nullptr;
    bool allowed = false;
    if (url && url->find_first_not_of(
          "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:/.-_?=&") == std::string::npos) {
      for (const char* base : {"https://aditusan.dev/", "https://rakkodock.aditusan.dev/",
                               "https://github.com/Sentinel-Android/", "https://play.google.com/",
                               "https://apps.microsoft.com/"}) {
        if (url->rfind(base, 0) == 0) allowed = true;
      }
    }
    bool ok = false;
    if (allowed) {
      auto open = [](const std::string& link) {
        const std::wstring target(link.begin(), link.end());
        return reinterpret_cast<INT_PTR>(ShellExecuteW(nullptr, L"open", target.c_str(),
            nullptr, nullptr, SW_SHOWNORMAL)) > 32;
      };
      const std::string detail = "https://apps.microsoft.com/detail/";
      const std::string search = "https://apps.microsoft.com/search?query=";
      if (url->rfind(detail, 0) == 0)
        ok = open("ms-windows-store://pdp/?ProductId=" + url->substr(detail.size()));
      else if (url->rfind(search, 0) == 0)
        ok = open("ms-windows-store://search/?query=" + url->substr(search.size()));
      if (!ok) ok = open(*url);
    }
    result->Success(flutter::EncodableValue(ok));
  });

  bridge_ = std::make_unique<FtpBridge>(GetHandle());
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "dev.aditusan.ftp/platform",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) { bridge_->Handle(call, std::move(result)); });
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
  brand_channel_.reset();
  channel_.reset();
  bridge_.reset();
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
