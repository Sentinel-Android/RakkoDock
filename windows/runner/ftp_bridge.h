#pragma once
#include <windows.h>
#include <flutter/method_call.h>
#include <flutter/method_result.h>
#include <flutter/encodable_value.h>
#include <memory>
#include "peer_webview.h"

class FtpBridge {
 public:
  explicit FtpBridge(HWND window);
  ~FtpBridge();
  void Handle(const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
 private:
  HWND window_;
  HANDLE tunnel_job_ = nullptr;
  std::shared_ptr<WebPeer> peer_;
};
