#ifndef RUNNER_NOTIFICATIONS_CHANNEL_H_
#define RUNNER_NOTIFICATIONS_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Native Windows notification and background surface for Amethyst Ecos.
//
// - Keeps a tray icon present for the whole process lifetime.
// - Shows balloon notifications through Shell_NotifyIcon.
// - Tray menu: Open Amethyst Ecos, connection status, Exit Amethyst Ecos.
// - Registers or removes automatic startup in the current user's Run key.
// - Exposes io.amethystecos/notifications and io.amethystecos/background.
class NotificationTray;

// Window messages posted by the tray to the main window.
constexpr UINT kTrayCallbackMessage = WM_APP + 101;
constexpr UINT kOpenWindowMessage = WM_APP + 102;
constexpr UINT kExitRequestedMessage = WM_APP + 103;
constexpr UINT kExitNowMessage = WM_APP + 104;
constexpr UINT_PTR kExitFallbackTimerId = 1;

NotificationTray* RegisterNotificationsChannel(
    flutter::BinaryMessenger* messenger, HWND window);

// Tray exit runs through Dart's onExitRequested handler so state is flushed
// before the window and engine are destroyed.

void UnregisterNotificationsChannel(NotificationTray* tray);

// Tray exit runs through Dart's onExitRequested handler so state is flushed
// before the window and engine are destroyed.
void RequestNotificationTrayExit(NotificationTray* tray);

// Handles tray callback messages routed from FlutterWindow::MessageHandler.
LRESULT HandleNotificationTrayMessage(NotificationTray* tray, WPARAM wparam,
                                      LPARAM lparam);

#endif  // RUNNER_NOTIFICATIONS_CHANNEL_H_
