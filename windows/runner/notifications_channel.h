#ifndef RUNNER_NOTIFICATIONS_CHANNEL_H_
#define RUNNER_NOTIFICATIONS_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Native Windows notification surface for Amethyst Ecos.
// Shows a tray balloon notification (Shell_NotifyIcon) with the event title
// and body. Returns a handle used to remove the tray icon on shutdown.
class NotificationTray;

NotificationTray* RegisterNotificationsChannel(
    flutter::BinaryMessenger* messenger, HWND window);

void UnregisterNotificationsChannel(NotificationTray* tray);

#endif  // RUNNER_NOTIFICATIONS_CHANNEL_H_
