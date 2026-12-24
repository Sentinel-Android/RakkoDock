#pragma once
#include <windows.h>
#include <functional>
#include <memory>
#include <string>
struct WebPeer;
std::shared_ptr<WebPeer> StartWebPeer(HWND parent, const std::wstring& url,
    const std::wstring& profile, std::function<void(bool,const std::string&)> done);
void StopWebPeer(std::shared_ptr<WebPeer>& peer);
