#ifndef RUNNER_BACKGROUND_CHANNEL_H_
#define RUNNER_BACKGROUND_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Native Linux background integration for Amethyst Ecos.
//
// - Intercepts window close and hides the window instead of exiting.
// - Creates a system tray icon with Open, connection status and Exit.
// - Registers or removes an XDG autostart entry when the user enables
//   automatic startup.
// - Exposes io.amethystecos/background for status, autostart and explicit
//   exit. Tray Exit notifies Dart first so local state can be flushed, then
//   terminates the process.
void amethyst_background_register(FlBinaryMessenger* messenger,
                                  GtkWindow* window);

#endif  // RUNNER_BACKGROUND_CHANNEL_H_
