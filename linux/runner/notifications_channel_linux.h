#ifndef RUNNER_NOTIFICATIONS_CHANNEL_LINUX_H_
#define RUNNER_NOTIFICATIONS_CHANNEL_LINUX_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Native Linux notifications through the freedesktop.org notification daemon.
//
// Uses org.freedesktop.Notifications over the session D-Bus. Action clicks
// ("default") present the window and forward the route to Dart. Every failure
// becomes a plain `false` result so the app keeps running without a daemon.
void amethyst_notifications_register(FlBinaryMessenger* messenger,
                                     GtkWindow* window);

#endif  // RUNNER_NOTIFICATIONS_CHANNEL_LINUX_H_
