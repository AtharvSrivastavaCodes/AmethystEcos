// Native Linux notifications for Amethyst Ecos.
//
// Calls org.freedesktop.Notifications.Notify over the session D-Bus. The
// notification carries a "default" action. When the user clicks it, the main
// window is presented and the stored route is sent to Dart over the
// io.amethystecos/notifications method channel. If no notification daemon is
// available every method returns a safe value and the app keeps working.

#include "notifications_channel_linux.h"

#include <gio/gio.h>

#include <cstring>
#include <string>

namespace {

constexpr const char* kNotifyBus = "org.freedesktop.Notifications";
constexpr const char* kNotifyPath = "/org/freedesktop/Notifications";
constexpr const char* kNotifyInterface = "org.freedesktop.Notifications";
constexpr const char* kAppName = "Amethyst Ecos";
constexpr const char* kAppIcon = "amethystecos";

struct NotificationsState {
  FlMethodChannel* channel = nullptr;
  GtkWindow* window = nullptr;
  GDBusConnection* bus = nullptr;
  guint action_subscription = 0;
  guint closed_subscription = 0;
  GHashTable* routes = nullptr;  // GUINT_TO_POINTER(id) -> gchar* route
  GMutex bus_mutex;
  GMutex routes_mutex;
};

// One notification or status request, run on a worker thread so a slow or
// missing desktop daemon never blocks the GTK main loop (PLAT-004).
struct AsyncRequest {
  FlMethodCall* call = nullptr;
  NotificationsState* state = nullptr;
  bool is_show = false;
  std::string title;
  std::string body;
  std::string route;
  std::string category;
  bool result = false;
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

const char* CategoryHint(const std::string& category) {
  if (category == "messages") return "im.received";
  if (category == "invitations") return "email.arrived";
  if (category == "devices") return "device.added";
  if (category == "files") return "transfer.complete";
  return "x-amethyst.ecosystem";
}

GDBusConnection* EnsureBus(NotificationsState* state) {
  g_mutex_lock(&state->bus_mutex);
  if (state->bus != nullptr) {
    GDBusConnection* existing = state->bus;
    g_mutex_unlock(&state->bus_mutex);
    return existing;
  }
  g_autoptr(GError) error = nullptr;
  GDBusConnection* bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) {
    g_mutex_unlock(&state->bus_mutex);
    return nullptr;
  }
  state->bus = bus;
  state->routes = g_hash_table_new_full(g_direct_hash, g_direct_equal, nullptr,
                                        g_free);
  state->action_subscription = g_dbus_connection_signal_subscribe(
      bus, kNotifyBus, kNotifyInterface, "ActionInvoked", kNotifyPath, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE,
      [](GDBusConnection*, const gchar*, const gchar*, const gchar*,
         const gchar*, GVariant* parameters, gpointer user_data) {
        auto* state = static_cast<NotificationsState*>(user_data);
        guint32 id = 0;
        const gchar* action = nullptr;
        g_variant_get(parameters, "(u&s)", &id, &action);
        if (action == nullptr || strcmp(action, "default") != 0) return;
        g_mutex_lock(&state->routes_mutex);
        const gchar* route = static_cast<const gchar*>(
            g_hash_table_lookup(state->routes, GUINT_TO_POINTER(id)));
        g_autofree gchar* route_copy = route != nullptr ? g_strdup(route)
                                                       : nullptr;
        g_hash_table_remove(state->routes, GUINT_TO_POINTER(id));
        g_mutex_unlock(&state->routes_mutex);
        if (state->window != nullptr) {
          gtk_widget_show(GTK_WIDGET(state->window));
          gtk_window_deiconify(state->window);
          gtk_window_present(state->window);
        }
        if (route_copy != nullptr && route_copy[0] != '\0' &&
            state->channel != nullptr) {
          FlValue* arg = fl_value_new_string(route_copy);
          fl_method_channel_invoke_method(state->channel, "onNotificationRoute",
                                          arg, nullptr, nullptr, nullptr);
          fl_value_unref(arg);
        }
      },
      state, nullptr);
  state->closed_subscription = g_dbus_connection_signal_subscribe(
      bus, kNotifyBus, kNotifyInterface, "NotificationClosed", kNotifyPath,
      nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      [](GDBusConnection*, const gchar*, const gchar*, const gchar*,
         const gchar*, GVariant* parameters, gpointer user_data) {
        auto* state = static_cast<NotificationsState*>(user_data);
        guint32 id = 0;
        guint32 reason = 0;
        g_variant_get(parameters, "(uu)", &id, &reason);
        g_mutex_lock(&state->routes_mutex);
        g_hash_table_remove(state->routes, GUINT_TO_POINTER(id));
        g_mutex_unlock(&state->routes_mutex);
      },
      state, nullptr);
  g_mutex_unlock(&state->bus_mutex);
  return bus;
}

bool DaemonAvailable(NotificationsState* state) {
  GDBusConnection* bus = EnsureBus(state);
  if (bus == nullptr) return false;
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "NameHasOwner",
      g_variant_new("(s)", kNotifyBus), G_VARIANT_TYPE("(b)"),
      G_DBUS_CALL_FLAGS_NONE, 800, nullptr, &error);
  if (reply == nullptr) return false;
  gboolean owned = FALSE;
  g_variant_get(reply, "(b)", &owned);
  return owned != FALSE;
}

bool ShowNotification(NotificationsState* state, const std::string& title,
                      const std::string& body, const std::string& route,
                      const std::string& category) {
  GDBusConnection* bus = EnsureBus(state);
  if (bus == nullptr) return false;
  GVariantBuilder hints;
  g_variant_builder_init(&hints, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&hints, "{sv}", "urgency", g_variant_new_byte(1));
  g_variant_builder_add(&hints, "{sv}", "category",
                        g_variant_new_string(CategoryHint(category)));
  g_variant_builder_add(&hints, "{sv}", "desktop-entry",
                        g_variant_new_string(kAppIcon));
  const gchar* actions[] = {"default", "Open", nullptr};
  g_autoptr(GVariant) parameters = g_variant_ref_sink(g_variant_new(
      "(susss^as@a{sv}i)", kAppName, guint32{0}, kAppIcon, title.c_str(),
      body.c_str(), actions, g_variant_builder_end(&hints), gint32{-1}));
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
      bus, kNotifyBus, kNotifyPath, kNotifyInterface, "Notify", parameters,
      G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, 2500, nullptr, &error);
  if (reply == nullptr) return false;
  guint32 id = 0;
  g_variant_get(reply, "(u)", &id);
  if (id != 0 && state->routes != nullptr) {
    g_mutex_lock(&state->routes_mutex);
    g_hash_table_insert(state->routes, GUINT_TO_POINTER(id),
                        g_strdup(route.c_str()));
    g_mutex_unlock(&state->routes_mutex);
  }
  return true;
}

gboolean RespondOnMain(gpointer user_data) {
  auto* request = static_cast<AsyncRequest*>(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (request->is_show) {
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(request->result)));
  } else {
    const gchar* method = fl_method_call_get_name(request->call);
    if (strcmp(method, "getStatus") == 0) {
      FlValue* map = fl_value_new_map();
      fl_value_set_string_take(map, "granted",
                               fl_value_new_bool(request->result));
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(map));
    } else {
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_bool(request->result)));
    }
  }
  fl_method_call_respond(request->call, response, nullptr);
  g_object_unref(request->call);
  delete request;
  return G_SOURCE_REMOVE;
}

gpointer RunRequest(gpointer user_data) {
  auto* request = static_cast<AsyncRequest*>(user_data);
  if (request->is_show) {
    request->result = ShowNotification(request->state, request->title,
                                       request->body, request->route,
                                       request->category);
  } else {
    request->result = DaemonAvailable(request->state);
  }
  g_idle_add(RespondOnMain, request);
  return nullptr;
}

void DispatchAsync(AsyncRequest* request) {
  g_thread_new("amethyst-notify", RunRequest, request);
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  (void)channel;
  auto* state = static_cast<NotificationsState*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (strcmp(method, "show") == 0) {
    auto* request = new AsyncRequest();
    request->call = FL_METHOD_CALL(g_object_ref(method_call));
    request->state = state;
    request->is_show = true;
    const std::string title = StringArg(args, "title");
    request->title = title.empty() ? std::string(kAppName) : title;
    request->body = StringArg(args, "body");
    request->route = StringArg(args, "route");
    request->category = StringArg(args, "category");
    DispatchAsync(request);
    return;
  } else if (strcmp(method, "requestPermission") == 0 ||
             strcmp(method, "getStatus") == 0) {
    auto* request = new AsyncRequest();
    request->call = FL_METHOD_CALL(g_object_ref(method_call));
    request->state = state;
    request->is_show = false;
    DispatchAsync(request);
    return;
  } else if (strcmp(method, "consumeRoute") == 0) {
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

void state_free(gpointer data) {
  auto* state = static_cast<NotificationsState*>(data);
  if (state->bus != nullptr) {
    if (state->action_subscription != 0) {
      g_dbus_connection_signal_unsubscribe(state->bus,
                                           state->action_subscription);
    }
    if (state->closed_subscription != 0) {
      g_dbus_connection_signal_unsubscribe(state->bus,
                                           state->closed_subscription);
    }
    g_object_unref(state->bus);
  }
  if (state->routes != nullptr) g_hash_table_unref(state->routes);
  delete state;
}

}  // namespace

void amethyst_notifications_register(FlBinaryMessenger* messenger,
                                     GtkWindow* window) {
  if (messenger == nullptr) return;
  auto* state = new NotificationsState();
  state->window = window;
  g_mutex_init(&state->bus_mutex);
  g_mutex_init(&state->routes_mutex);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "io.amethystecos/notifications", FL_METHOD_CODEC(codec));
  // Keep the channel (and with it the method handler and state) alive for the
  // whole process. The create reference is stored in state.
  state->channel = channel;
  fl_method_channel_set_method_call_handler(channel, method_call_cb, state,
                                            state_free);
}
