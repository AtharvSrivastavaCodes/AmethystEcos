// Native Windows notifications, tray icon and background preferences.
//
// Uses Shell_NotifyIcon balloon notifications so the app can show operating
// system notifications without an MSIX package identity. The tray icon stays
// visible while the process runs; clicking it reopens the hidden window and
// its menu offers Open, connection status and Exit. Automatic startup uses
// the current user's Run registry key with the --background argument so the
// app starts hidden in the tray.

#include "notifications_channel.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <cwchar>
#include <memory>
#include <string>
#include <vector>

#include "resource.h"

namespace {

constexpr const wchar_t kRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t kRunValue[] = L"Amethyst Ecos";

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

bool BoolArg(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return false;
  if (const auto* value = std::get_if<bool>(&it->second)) {
    return *value;
  }
  return false;
}

std::wstring ExecutablePath() {
  wchar_t buffer[MAX_PATH * 4];
  const DWORD length =
      ::GetModuleFileNameW(nullptr, buffer, static_cast<DWORD>(sizeof(buffer) /
                                                                sizeof(buffer[0])));
  if (length == 0 || length >= sizeof(buffer) / sizeof(buffer[0])) return {};
  return std::wstring(buffer, length);
}

bool IsAutoStartEnabled() {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0, KEY_QUERY_VALUE, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD size = 0;
  const LSTATUS status =
      ::RegQueryValueExW(key, kRunValue, nullptr, &type, nullptr, &size);
  ::RegCloseKey(key);
  return status == ERROR_SUCCESS && type == REG_SZ && size > 0;
}

bool SetAutoStart(bool enabled) {
  if (!enabled) {
    HKEY key = nullptr;
    if (::RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0, KEY_SET_VALUE, &key) !=
        ERROR_SUCCESS) {
      return true;
    }
    const LSTATUS status = ::RegDeleteValueW(key, kRunValue);
    ::RegCloseKey(key);
    return status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND;
  }
  const std::wstring exe = ExecutablePath();
  if (exe.empty()) return false;
  const std::wstring command = L"\"" + exe + L"\" --background";
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kRunKey, 0, KEY_SET_VALUE, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  const LSTATUS status = ::RegSetValueExW(
      key, kRunValue, 0, REG_SZ,
      reinterpret_cast<const BYTE*>(command.c_str()),
      static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  ::RegCloseKey(key);
  return status == ERROR_SUCCESS;
}

}  // namespace

class NotificationTray {
 public:
  NotificationTray(flutter::BinaryMessenger* messenger, HWND window)
      : window_(window),
        notifications_channel_(std::make_unique<
                               flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, "io.amethystecos/notifications",
            &flutter::StandardMethodCodec::GetInstance())),
        background_channel_(std::make_unique<
                            flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, "io.amethystecos/background",
            &flutter::StandardMethodCodec::GetInstance())) {
    AddTrayIcon();

    notifications_channel_->SetMethodCallHandler(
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
            route_ = StringArg(*args, "route");
            result->Success(flutter::EncodableValue(Show(title, body)));
            return;
          }
          if (call.method_name() == "requestPermission") {
            result->Success(flutter::EncodableValue(true));
            return;
          }
          if (call.method_name() == "getStatus") {
            // Windows does not expose Focus Assist or per-app notification
            // permission to a plain Win32 process, so report unknown
            // instead of claiming a verified grant (PLAT-007).
            flutter::EncodableMap status;
            status[flutter::EncodableValue("granted")] =
                flutter::EncodableValue();
            result->Success(flutter::EncodableValue(status));
            return;
          }
          if (call.method_name() == "consumeRoute") {
            if (pending_route_.empty()) {
              result->Success(flutter::EncodableValue());
            } else {
              result->Success(flutter::EncodableValue(pending_route_));
              pending_route_.clear();
            }
            return;
          }
          result->NotImplemented();
        });

    background_channel_->SetMethodCallHandler(
        [this](const flutter::MethodCall<flutter::EncodableValue>& call,
               std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                   result) {
          const std::string& method = call.method_name();
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (method == "getStatus") {
            flutter::EncodableMap status;
            status[flutter::EncodableValue("supported")] =
                flutter::EncodableValue(true);
            status[flutter::EncodableValue("autoStart")] =
                flutter::EncodableValue(IsAutoStartEnabled());
            status[flutter::EncodableValue("backgroundActive")] =
                flutter::EncodableValue(true);
            status[flutter::EncodableValue("trayAvailable")] =
                flutter::EncodableValue(icon_added_);
            status[flutter::EncodableValue("foregroundService")] =
                flutter::EncodableValue(false);
            result->Success(flutter::EncodableValue(status));
            return;
          }
          if (method == "setAutoStart") {
            const bool enabled = args != nullptr && BoolArg(*args, "enabled");
            result->Success(flutter::EncodableValue(SetAutoStart(enabled)));
            return;
          }
          if (method == "updateStatus") {
            if (args != nullptr) UpdateStatus(StringArg(*args, "text"));
            result->Success();
            return;
          }
          if (method == "showWindow") {
            if (window_ != nullptr) {
              ::PostMessageW(window_, kOpenWindowMessage, 0, 0);
            }
            result->Success();
            return;
          }
          if (method == "setBackgroundService") {
            result->Success(flutter::EncodableValue(true));
            return;
          }
          if (method == "quit") {
            if (window_ != nullptr) {
              ::PostMessageW(window_, kExitNowMessage, 0, 0);
            }
            result->Success();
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

  // Called when the tray Exit action is chosen or Dart requests exit. Dart
  // receives onExitRequested, flushes state, then calls quit().
  void RequestExit() {
    if (exit_requested_) return;
    exit_requested_ = true;
    if (background_channel_ != nullptr) {
      background_channel_->InvokeMethod("onExitRequested", nullptr);
    }
  }

  void AddTrayIcon() {
    if (window_ == nullptr) return;
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(NOTIFYICONDATAW);
    data.hWnd = window_;
    data.uID = kTrayId;
    data.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
    data.uCallbackMessage = kTrayCallbackMessage;
    data.hIcon = static_cast<HICON>(
        ::LoadImageW(::GetModuleHandleW(nullptr),
                     MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, 0, 0,
                     LR_DEFAULTSIZE));
    if (data.hIcon == nullptr) {
      data.hIcon = ::LoadIconW(nullptr, IDI_APPLICATION);
    }
    wcscpy_s(data.szTip, L"Amethyst Ecos");
    if (::Shell_NotifyIconW(NIM_ADD, &data)) {
      icon_added_ = true;
    }
  }

  bool Show(const std::string& title, const std::string& body) {
    if (window_ == nullptr) return false;
    if (!icon_added_) AddTrayIcon();
    if (!icon_added_) return false;
    NOTIFYICONDATAW info{};
    info.cbSize = sizeof(NOTIFYICONDATAW);
    info.hWnd = window_;
    info.uID = kTrayId;
    info.uFlags = NIF_INFO;
    info.dwInfoFlags = NIIF_INFO;
    wcscpy_s(info.szInfoTitle, L"Amethyst Ecos");
    const std::wstring wideTitle = Utf8ToWide(title);
    if (!wideTitle.empty()) {
      wcsncpy_s(info.szInfoTitle, _TRUNCATE, wideTitle.c_str(), _TRUNCATE);
    }
    const std::wstring wideBody = Utf8ToWide(body);
    wcsncpy_s(info.szInfo, _TRUNCATE, wideBody.c_str(), _TRUNCATE);
    return ::Shell_NotifyIconW(NIM_MODIFY, &info) != FALSE;
  }

  void UpdateStatus(const std::string& text) {
    status_ = Utf8ToWide(text);
    if (!icon_added_ || window_ == nullptr) return;
    NOTIFYICONDATAW info{};
    info.cbSize = sizeof(NOTIFYICONDATAW);
    info.hWnd = window_;
    info.uID = kTrayId;
    info.uFlags = NIF_TIP;
    if (status_.empty()) {
      wcscpy_s(info.szTip, L"Amethyst Ecos");
    } else {
      const std::wstring tip = L"Amethyst Ecos - " + status_;
      wcsncpy_s(info.szTip, _TRUNCATE, tip.c_str(), _TRUNCATE);
    }
    ::Shell_NotifyIconW(NIM_MODIFY, &info);
  }

  LRESULT HandleMessage(WPARAM wparam, LPARAM lparam) {
    (void)wparam;
    if (window_ == nullptr) return 0;
    switch (lparam) {
      case NIN_BALLOONUSERCLICK:
        // Deliver the notification route to Dart and bring the window back.
        if (!route_.empty() && notifications_channel_ != nullptr) {
          pending_route_ = route_;
          flutter::EncodableValue route_value(pending_route_);
          notifications_channel_->InvokeMethod("onNotificationRoute",
                                               &route_value);
        }
        ::PostMessageW(window_, kOpenWindowMessage, 0, 0);
        return 0;
      case WM_LBUTTONUP:
      case WM_LBUTTONDBLCLK:
        ::PostMessageW(window_, kOpenWindowMessage, 0, 0);
        return 0;
      case WM_RBUTTONUP:
      case WM_CONTEXTMENU:
        ShowContextMenu();
        return 0;
      default:
        return 0;
    }
  }

 private:
  void ShowContextMenu() {
    if (window_ == nullptr) return;
    HMENU menu = ::CreatePopupMenu();
    if (menu == nullptr) return;
    ::AppendMenuW(menu, MF_STRING, 1, L"Open Amethyst Ecos");
    std::wstring statusItem = L"Connection:";
    if (!status_.empty()) statusItem += L" " + status_;
    ::AppendMenuW(menu, MF_STRING | MF_GRAYED, 2, statusItem.c_str());
    ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    ::AppendMenuW(menu, MF_STRING, 3, L"Exit Amethyst Ecos");
    ::SetForegroundWindow(window_);
    POINT point{};
    ::GetCursorPos(&point);
    const int command = ::TrackPopupMenu(
        menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y,
        0, window_, nullptr);
    ::DestroyMenu(menu);
    if (command == 1) {
      ::PostMessageW(window_, kOpenWindowMessage, 0, 0);
    } else if (command == 3) {
      RequestExit();
      ::PostMessageW(window_, kExitRequestedMessage, 0, 0);
    }
  }

  static constexpr UINT kTrayId = 0x451;

  HWND window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      notifications_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      background_channel_;
  bool icon_added_ = false;
  bool exit_requested_ = false;
  std::string route_;
  std::string pending_route_;
  std::wstring status_ = L"Starting local network";
};

NotificationTray* RegisterNotificationsChannel(
    flutter::BinaryMessenger* messenger, HWND window) {
  if (messenger == nullptr || window == nullptr) return nullptr;
  return new NotificationTray(messenger, window);
}

void UnregisterNotificationsChannel(NotificationTray* tray) {
  delete tray;
}

LRESULT HandleNotificationTrayMessage(NotificationTray* tray, WPARAM wparam,
                                      LPARAM lparam) {
  if (tray == nullptr) return 0;
  return tray->HandleMessage(wparam, lparam);
}

void RequestNotificationTrayExit(NotificationTray* tray) {
  if (tray == nullptr) return;
  tray->RequestExit();
}
