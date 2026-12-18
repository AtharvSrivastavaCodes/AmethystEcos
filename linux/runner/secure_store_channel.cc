// Native Linux secure storage for AmethystEcos.
//
// Uses the libsecret C API directly. All failures are returned as method
// channel errors, never as C++ exceptions, because an exception that leaves a
// method call handler terminates the Flutter engine.
//
// Each secret is stored as one libsecret item in the default collection with
// attributes (account, key). The application ID keeps items private to
// AmethystEcos.

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <libsecret/secret.h>

#include <cstring>
#include <string>

namespace {

constexpr const char* kServiceName = "org.freedesktop.secrets";
constexpr const char* kAccountId =
    APPLICATION_ID ".secureStore.v1";

// Schema for current items.
const SecretSchema kItemSchema = {
    APPLICATION_ID ".SecureStore",
    SECRET_SCHEMA_NONE,
    {
        {"account", SECRET_SCHEMA_ATTRIBUTE_STRING},
        {"key", SECRET_SCHEMA_ATTRIBUTE_STRING},
        {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING},
    },
    0, 0, 0, 0, 0, nullptr,
};

// Schema used by earlier releases (flutter_secure_storage_linux stores the
// whole map in one item under this schema and attribute). Read-only here, so
// an existing device seed is migrated instead of replaced.
const SecretSchema kLegacySchema = {
    APPLICATION_ID "/FlutterSecureStorage",
    SECRET_SCHEMA_NONE,
    {
        {"account", SECRET_SCHEMA_ATTRIBUTE_STRING},
        {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING},
    },
    0, 0, 0, 0, 0, nullptr,
};

const gchar* kLegacyAccount = APPLICATION_ID ".secureStorage";

struct ServiceCheck {
  bool ok;
  gchar* message;
};

// Returns quickly when no Secret Service is reachable. It first asks the bus
// whether the name has an owner, then asks D-Bus to activate it once. This
// avoids blocking inside libsecret for a long activation timeout.
ServiceCheck checkSecretService() {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus == nullptr) {
    return {false,
            g_strdup_printf(
                "No D-Bus session bus is available (%s). A desktop session "
                "with a Secret Service keyring is required.",
                error != nullptr ? error->message : "unknown error")};
  }

  auto nameHasOwner = [&]() -> bool {
    g_autoptr(GError) callError = nullptr;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
        "org.freedesktop.DBus", "NameHasOwner",
        g_variant_new("(s)", kServiceName), G_VARIANT_TYPE("(b)"),
        G_DBUS_CALL_FLAGS_NONE, 1500, nullptr, &callError);
    if (reply == nullptr) return false;
    gboolean owned = FALSE;
    g_variant_get(reply, "(b)", &owned);
    return owned == TRUE;
  };

  if (nameHasOwner()) return {true, nullptr};

  // Try D-Bus activation once. Failure is reported, not fatal.
  {
    g_autoptr(GError) callError = nullptr;
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
        "org.freedesktop.DBus", "StartServiceByName",
        g_variant_new("(su)", kServiceName, 0), G_VARIANT_TYPE("(u)"),
        G_DBUS_CALL_FLAGS_NONE, 3000, nullptr, &callError);
    (void)reply;
  }
  if (nameHasOwner()) return {true, nullptr};

  return {
      false,
      g_strdup(
          "The Secret Service keyring (org.freedesktop.secrets) is not "
          "running. Start a keyring service for your desktop session (for "
          "example: 'systemctl --user enable --now oo7-daemon' on Fedora XFCE, "
          "or install and start gnome-keyring) and try again. AmethystEcos "
          "does not store its private device key in plain text.")};
}

FlMethodResponse* errorResponse(const char* code, const char* message) {
  return FL_METHOD_RESPONSE(
      fl_method_error_response_new(code, message, nullptr));
}

FlMethodResponse* secretError(const char* context, GError* error) {
  if (error != nullptr &&
      g_error_matches(error, SECRET_ERROR, SECRET_ERROR_IS_LOCKED)) {
    return errorResponse(
        "KeyringLocked",
        "The login keyring is locked. Unlock it and try again.");
  }
  g_autofree gchar* safe = g_utf8_make_valid(
      error != nullptr ? error->message : "unknown error", -1);
  g_autofree gchar* message =
      g_strdup_printf("%s failed: %s", context, safe);
  g_warning("amethystecos secure store error: %s", message);
  return errorResponse("SecureStorageUnavailable", message);
}

FlMethodResponse* handleRead(const gchar* key, bool legacy) {
  ServiceCheck check = checkSecretService();
  if (!check.ok) {
    g_autofree gchar* message = check.message;
    g_warning("amethystecos secure store unavailable: %s", message);
    return errorResponse("SecureStorageUnavailable", message);
  }

  g_autoptr(GError) error = nullptr;
  g_autofree gchar* raw = nullptr;
  if (legacy) {
    raw = secret_password_lookup_sync(&kLegacySchema, nullptr, &error,
                                      "account", kLegacyAccount, nullptr);
  } else {
    raw = secret_password_lookup_sync(&kItemSchema, nullptr, &error,
                                      "account", kAccountId, "key", key,
                                      nullptr);
  }
  if (error != nullptr) {
    if (g_error_matches(error, SECRET_ERROR, SECRET_ERROR_NO_SUCH_OBJECT)) {
      return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
    return secretError("Reading from the keyring", error);
  }
  if (raw == nullptr) {
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  return FL_METHOD_RESPONSE(
      fl_method_success_response_new(fl_value_new_string(raw)));
}

FlMethodResponse* handleWrite(const gchar* key, const gchar* value) {
  ServiceCheck check = checkSecretService();
  if (!check.ok) {
    g_autofree gchar* message = check.message;
    g_warning("amethystecos secure store unavailable: %s", message);
    return errorResponse("SecureStorageUnavailable", message);
  }

  g_autoptr(GError) error = nullptr;
  gboolean stored = secret_password_store_sync(
      &kItemSchema, SECRET_COLLECTION_DEFAULT, "AmethystEcos device key",
      value, nullptr, &error, "account", kAccountId, "key", key, nullptr);
  if (error != nullptr) {
    return secretError("Storing the device key in the keyring", error);
  }
  if (!stored) {
    return errorResponse(
        "SecureStorageUnavailable",
        "The keyring refused to store the device key. Unlock the keyring and "
        "try again.");
  }
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

FlMethodResponse* handleDelete(const gchar* key) {
  ServiceCheck check = checkSecretService();
  if (!check.ok) {
    g_autofree gchar* message = check.message;
    g_warning("amethystecos secure store unavailable: %s", message);
    return errorResponse("SecureStorageUnavailable", message);
  }

  g_autoptr(GError) error = nullptr;
  secret_password_clear_sync(&kItemSchema, nullptr, &error, "account",
                             kAccountId, "key", key, nullptr);
  if (error != nullptr &&
      !g_error_matches(error, SECRET_ERROR, SECRET_ERROR_NO_SUCH_OBJECT)) {
    return secretError("Deleting the device key from the keyring", error);
  }
  return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  (void)channel;
  (void)user_data;
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  const bool argsIsMap =
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
  const bool needsArgs = strcmp(method, "read") == 0 ||
                         strcmp(method, "write") == 0 ||
                         strcmp(method, "delete") == 0;
  if (needsArgs && !argsIsMap) {
    g_autoptr(FlMethodResponse) response = errorResponse(
        "BadArguments", "Secure storage arguments must be a map.");
    fl_method_call_respond(method_call, response, nullptr);
    return;
  }

  FlValue* keyValue =
      argsIsMap ? fl_value_lookup_string(args, "key") : nullptr;
  FlValue* valueField =
      argsIsMap ? fl_value_lookup_string(args, "value") : nullptr;
  const gchar* key = (keyValue != nullptr &&
                      fl_value_get_type(keyValue) == FL_VALUE_TYPE_STRING)
                         ? fl_value_get_string(keyValue)
                         : nullptr;
  const gchar* value = (valueField != nullptr &&
                        fl_value_get_type(valueField) == FL_VALUE_TYPE_STRING)
                           ? fl_value_get_string(valueField)
                           : nullptr;

  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "read") == 0 && key != nullptr) {
    response = handleRead(key, false);
  } else if (strcmp(method, "readLegacy") == 0) {
    response = handleRead(nullptr, true);
  } else if (strcmp(method, "write") == 0 && key != nullptr &&
             value != nullptr) {
    response = handleWrite(key, value);
  } else if (strcmp(method, "delete") == 0 && key != nullptr) {
    response = handleDelete(key);
  } else if (strcmp(method, "ping") == 0) {
    ServiceCheck check = checkSecretService();
    if (check.ok) {
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_bool(TRUE)));
    } else {
      g_autofree gchar* message = check.message;
      response = errorResponse("SecureStorageUnavailable", message);
    }
  } else {
    response =
        FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

}  // namespace

// Registers the "io.amethystecos/secure_store" channel with the engine.
void amethyst_secure_store_register(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel =
      fl_method_channel_new(messenger, "io.amethystecos/secure_store",
                            FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr,
                                            nullptr);
}
