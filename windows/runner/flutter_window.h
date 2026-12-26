#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "win32_window.h"

class FileDropTarget;
class NotificationTray;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  // When |start_hidden| is true (automatic startup), the window stays hidden
  // in the tray and the engine runs in the background.
  explicit FlutterWindow(const flutter::DartProject& project,
                         bool start_hidden = false);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // Starts minimised to the tray when launched by automatic startup.
  bool start_hidden_ = false;

  // True after the tray Exit action starts the Dart flush handshake.
  bool exit_requested_ = false;

  // True after the tray Exit action so WM_CLOSE really destroys the window.
  bool exiting_ = false;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native OLE drop target for file drag-and-drop into the window.
  FileDropTarget* drop_target_ = nullptr;

  // Native tray notification surface.
  NotificationTray* notification_tray_ = nullptr;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
