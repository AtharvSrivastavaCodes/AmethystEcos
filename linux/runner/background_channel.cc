// Native Linux background execution for Amethyst Ecos.
//
// GtkStatusIcon is deprecated in GTK 3 but remains the portable XEmbed tray
// icon available on Xfce and other desktops without extra dependencies.
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
//
// Closing the main window hides it to the system tray. The process, its
// Flutter engine, network connections and notification listeners stay alive.
// Exit from the tray asks Dart to flush state, then quits the GApplication.
// Automatic startup is an XDG autostart .desktop file that passes
// --background so the window starts hidden.

#include "background_channel.h"

#include <gio/gio.h>
#include <glib/gstdio.h>

#include <cstring>
#include <string>

namespace {

constexpr const char* kAutostartName = "amethystecos.desktop";

struct BackgroundState {
  FlMethodChannel* channel = nullptr;
  GtkWindow* window = nullptr;
  GtkStatusIcon* tray = nullptr;
  GtkWidget* menu = nullptr;
  GtkWidget* status_item = nullptr;
  guint fallback_timer = 0;
  bool quitting = false;
  std::string status_text = "Starting local network";
};

std::string StringArg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return {};
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return {};
  }
  const gchar* text = fl_value_get_string(value);
  return text != nullptr ? std::string(text) : std::string();
}

bool BoolArg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_BOOL) {
    return false;
  }
  return fl_value_get_bool(value);
}

std::string AutostartPath() {
  g_autofree gchar* config = g_build_filename(g_get_user_config_dir(),
                                              "autostart", nullptr);
  g_autofree gchar* path = g_build_filename(config, kAutostartName, nullptr);
  return std::string(path);
}

bool AutoStartEnabled() {
  const std::string path = AutostartPath();
  return g_file_test(path.c_str(), G_FILE_TEST_EXISTS) != FALSE;
}

bool SetAutoStart(bool enabled) {
  const std::string path = AutostartPath();
  if (!enabled) {
    if (g_file_test(path.c_str(), G_FILE_TEST_EXISTS)) {
      return g_remove(path.c_str()) == 0;
    }
    return true;
  }
  g_autofree gchar* dir = g_build_filename(g_get_user_config_dir(),
                                           "autostart", nullptr);
  if (g_mkdir_with_parents(dir, 0700) != 0) return false;
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
  if (exe == nullptr || exe[0] == '\0') {
    exe = g_strdup(g_get_prgname());
  }
  g_autofree gchar* quoted = g_shell_quote(exe);
  g_autofree gchar* content = g_strdup_printf(
      "[Desktop Entry]\n"
      "Type=Application\n"
      "Name=Amethyst Ecos\n"
      "Comment=Keep Amethyst Ecos connected in the background\n"
      "Exec=%s --background\n"
      "Icon=amethystecos\n"
      "Terminal=false\n"
      "X-GNOME-Autostart-enabled=true\n"
      "StartupWMClass=io.amethystecos.AmethystEcos\n",
      quoted);
  if (!g_file_set_contents(path.c_str(), content, -1, nullptr)) return false;
  g_chmod(path.c_str(), 0644);
  return true;
}

void PresentWindow(BackgroundState* state) {
  if (state->window == nullptr) return;
  gtk_widget_show(GTK_WIDGET(state->window));
  gtk_window_deiconify(state->window);
  gtk_window_present(state->window);
}

void QuitNow(BackgroundState* state) {
  if (state->quitting) return;
  state->quitting = true;
  if (state->tray != nullptr) {
    gtk_status_icon_set_visible(state->tray, FALSE);
  }
  GtkApplication* app = state->window != nullptr
                            ? gtk_window_get_application(state->window)
                            : nullptr;
  if (app != nullptr) {
    for (GList* windows = gtk_application_get_windows(app);
         windows != nullptr; windows = windows->next) {
      gtk_widget_destroy(GTK_WIDGET(windows->data));
    }
    g_application_quit(G_APPLICATION(app));
  } else {
    gtk_main_quit();
  }
}

gboolean FallbackQuit(gpointer user_data) {
  auto* state = static_cast<BackgroundState*>(user_data);
  state->fallback_timer = 0;
  QuitNow(state);
  return G_SOURCE_REMOVE;
}

void RequestExit(BackgroundState* state) {
  if (state->channel != nullptr) {
    fl_method_channel_invoke_method(state->channel, "onExitRequested", nullptr,
                                    nullptr, nullptr, nullptr);
  }
  // If Dart cannot answer (engine gone), terminate anyway. This safety
  // timeout is longer than Dart's 3-second state flush budget (PLAT-002).
  if (state->fallback_timer == 0) {
    state->fallback_timer = g_timeout_add_seconds(6, FallbackQuit, state);
  }
}

void OnTrayActivate(GtkStatusIcon* icon, gpointer user_data) {
  (void)icon;
  PresentWindow(static_cast<BackgroundState*>(user_data));
}

void OnTrayPopupMenu(GtkStatusIcon* icon, guint button, guint activate_time,
                     gpointer user_data) {
  (void)icon;
  (void)button;
  auto* state = static_cast<BackgroundState*>(user_data);
  if (state->menu == nullptr) return;
  gtk_widget_show_all(state->menu);
  gtk_menu_popup_at_pointer(GTK_MENU(state->menu), nullptr);
  (void)activate_time;
}

void OnOpenClicked(GtkMenuItem* item, gpointer user_data) {
  (void)item;
  PresentWindow(static_cast<BackgroundState*>(user_data));
}

void OnExitClicked(GtkMenuItem* item, gpointer user_data) {
  (void)item;
  RequestExit(static_cast<BackgroundState*>(user_data));
}

void BuildTray(BackgroundState* state) {
  GtkStatusIcon* tray = gtk_status_icon_new_from_icon_name("amethystecos");
  if (tray == nullptr) tray = gtk_status_icon_new_from_icon_name("network-workgroup");
  if (tray == nullptr) {
    state->tray = nullptr;
    return;
  }
  state->tray = tray;
  gtk_status_icon_set_tooltip_text(tray, "Amethyst Ecos");
  gtk_status_icon_set_visible(tray, TRUE);
  g_signal_connect(tray, "activate", G_CALLBACK(OnTrayActivate), state);
  g_signal_connect(tray, "popup-menu", G_CALLBACK(OnTrayPopupMenu), state);

  GtkWidget* menu = gtk_menu_new();
  GtkWidget* open_item = gtk_menu_item_new_with_label("Open Amethyst Ecos");
  g_signal_connect(open_item, "activate", G_CALLBACK(OnOpenClicked), state);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), open_item);

  GtkWidget* status_item =
      gtk_menu_item_new_with_label("Connection: starting local network");
  gtk_widget_set_sensitive(status_item, FALSE);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), status_item);

  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());

  GtkWidget* exit_item = gtk_menu_item_new_with_label("Exit Amethyst Ecos");
  g_signal_connect(exit_item, "activate", G_CALLBACK(OnExitClicked), state);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), exit_item);

  state->menu = menu;
  state->status_item = status_item;
  g_object_ref_sink(menu);
}

gboolean OnDeleteEvent(GtkWidget* widget, GdkEvent* event, gpointer user_data) {
  (void)widget;
  (void)event;
  auto* state = static_cast<BackgroundState*>(user_data);
  if (state->quitting) return FALSE;
  // Hide instead of destroying the window. The app keeps running.
  if (state->window != nullptr) {
    gtk_widget_hide(GTK_WIDGET(state->window));
  }
  return TRUE;
}

void UpdateStatusText(BackgroundState* state, const std::string& text) {
  state->status_text = text;
  if (state->status_item != nullptr) {
    g_autofree gchar* label = g_strdup_printf("Connection: %s", text.c_str());
    gtk_menu_item_set_label(GTK_MENU_ITEM(state->status_item), label);
  }
  if (state->tray != nullptr) {
    g_autofree gchar* tooltip =
        g_strdup_printf("Amethyst Ecos\n%s", text.c_str());
    gtk_status_icon_set_tooltip_text(state->tray, tooltip);
  }
}

FlValue* BuildStatus(BackgroundState* state) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "supported", fl_value_new_bool(TRUE));
  fl_value_set_string_take(map, "autoStart",
                           fl_value_new_bool(AutoStartEnabled()));
  fl_value_set_string_take(map, "backgroundActive", fl_value_new_bool(TRUE));
  fl_value_set_string_take(map, "trayAvailable",
                           fl_value_new_bool(state->tray != nullptr));
  fl_value_set_string_take(map, "foregroundService",
                           fl_value_new_bool(FALSE));
  return map;
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  (void)channel;
  auto* state = static_cast<BackgroundState*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (strcmp(method, "getStatus") == 0) {
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(BuildStatus(state)));
  } else if (strcmp(method, "setAutoStart") == 0) {
    const bool enabled = BoolArg(args, "enabled");
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(
        fl_value_new_bool(SetAutoStart(enabled))));
  } else if (strcmp(method, "updateStatus") == 0) {
    UpdateStatusText(state, StringArg(args, "text"));
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method, "showWindow") == 0) {
    PresentWindow(state);
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else if (strcmp(method, "setBackgroundService") == 0) {
    // Desktop keeps the process alive after hiding the window.
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (strcmp(method, "quit") == 0) {
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
    fl_method_call_respond(method_call, response, nullptr);
    if (state->fallback_timer != 0) {
      g_source_remove(state->fallback_timer);
      state->fallback_timer = 0;
    }
    QuitNow(state);
    return;
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

void state_free(gpointer data) {
  auto* state = static_cast<BackgroundState*>(data);
  if (state->tray != nullptr) g_object_unref(state->tray);
  if (state->menu != nullptr) g_object_unref(state->menu);
  delete state;
}

}  // namespace

void amethyst_background_register(FlBinaryMessenger* messenger,
                                  GtkWindow* window) {
  if (messenger == nullptr || window == nullptr) return;
  auto* state = new BackgroundState();
  state->window = window;
  BuildTray(state);
  g_signal_connect(window, "delete-event", G_CALLBACK(OnDeleteEvent), state);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "io.amethystecos/background", FL_METHOD_CODEC(codec));
  // Keep the channel (and with it the method handler and state) alive for the
  // whole process. The create reference is stored in state.
  state->channel = channel;
  fl_method_channel_set_method_call_handler(channel, method_call_cb, state,
                                            state_free);
}
