// Native Windows notifications for Amethyst Ecos.
//
// Uses Shell_NotifyIcon balloon notifications so the app can show operating
// system notifications without an MSIX package identity. The icon is removed
// cleanly during shutdown.

#include "notifications_channel.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <string>

#include "resource.h"

namespace {

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return {};
  const int size = ::MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                                         static_cast<int>(input.size()),
                                         nullptr, 0);
  if (size <= 0) return {};
  std::wstring out(static_cast<size_t>(size), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                        static_cast<int>(input.size()), out.data(), size);
  return out;
}

std::string StringArg(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return {};
  if (const auto* value = std::get_if<std::string>(&it->second)) {
    return *value;
  }
  return {};
}

}  // namespace

class NotificationTray {
 public:
  NotificationTray(flutter::BinaryMessenger* messenger, HWND window)
      : window_(window),
        channel_(std::make_unique<
                 flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, "io.amethystecos/notifications",
            &flutter::StandardMethodCodec::GetInstance())) {
    channel_->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) {
          if (call.method_name() == "show") {
            const auto* args =
                std::get_if<flutter::EncodableMap>(call.arguments());
            if (args == nullptr) {
              result->Success(flutter::EncodableValue(false));
              return;
            }
            const std::string title = StringArg(*args, "title");
            const std::string body = StringArg(*args, "body");
            result->Success(flutter::EncodableValue(Show(title, body)));
            return;
          }
          if (call.method_name() == "requestPermission") {
            // Windows shows notifications when system settings allow them.
            result->Success(flutter::EncodableValue(true));
            return;
          }
          if (call.method_name() == "consumeRoute") {
            result->Success(flutter::EncodableValue());
            return;
          }
          result->NotImplemented();
        });
  }

  ~NotificationTray() {
    if (icon_added_) {
      NOTIFYICONDATAW data{};
      data.cbSize = sizeof(NOTIFYICONDATAW);
      data.hWnd = window_;
      data.uID = kTrayId;
      ::Shell_NotifyIconW(NIM_DELETE, &data);
      icon_added_ = false;
    }
  }

  bool Show(const std::string& title, const std::string& body) {
    if (window_ == nullptr) return false;
    if (!icon_added_) {
      NOTIFYICONDATAW data{};
      data.cbSize = sizeof(NOTIFYICONDATAW);
      data.hWnd = window_;
      data.uID = kTrayId;
      data.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
      data.uCallbackMessage = kCallbackMessage;
      data.hIcon = static_cast<HICON>(
          ::LoadImageW(::GetModuleHandleW(nullptr),
                       MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, 0, 0,
                       LR_DEFAULTSIZE));
      if (data.hIcon == nullptr) {
        data.hIcon = ::LoadIconW(nullptr, IDI_APPLICATION);
      }
      wcscpy_s(data.szTip, L"Amethyst Ecos");
      if (!::Shell_NotifyIconW(NIM_ADD, &data)) return false;
      icon_added_ = true;
    }
    NOTIFYICONDATAW info{};
    info.cbSize = sizeof(NOTIFYICONDATAW);
    info.hWnd = window_;
    info.uID = kTrayId;
    info.uFlags = NIF_INFO;
    info.dwInfoFlags = NIIF_INFO;
    wcscpy_s(info.szInfoTitle, L"Amethyst Ecos");
    const std::wstring wideTitle = Utf8ToWide(title);
    if (!wideTitle.empty()) {
      wcsncpy_s(info.szInfoTitle, _TRUNCATE, wideTitle.c_str(),
                _TRUNCATE);
    }
    const std::wstring wideBody = Utf8ToWide(body);
    wcsncpy_s(info.szInfo, _TRUNCATE, wideBody.c_str(), _TRUNCATE);
    return ::Shell_NotifyIconW(NIM_MODIFY, &info) != FALSE;
  }

 private:
  static constexpr UINT kTrayId = 0x451;
  static constexpr UINT kCallbackMessage = WM_APP + 101;

  HWND window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool icon_added_ = false;
};

NotificationTray* RegisterNotificationsChannel(
    flutter::BinaryMessenger* messenger, HWND window) {
  if (messenger == nullptr || window == nullptr) return nullptr;
  return new NotificationTray(messenger, window);
}

void UnregisterNotificationsChannel(NotificationTray* tray) {
  delete tray;
}
