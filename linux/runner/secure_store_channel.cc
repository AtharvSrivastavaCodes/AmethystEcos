// Native Linux secure storage for Amethyst Ecos.
//
// Uses the libsecret C API directly. All failures are returned as method
// channel errors, never as C++ exceptions, because an exception that leaves a
// method handler terminates the Flutter engine.
//
// Secrets are stored as libsecret items in the default collection with
// attributes (account, key). The application ID keeps items private to
// Amethyst Ecos. When no Secret Service provider is running, the channel first
// asks the session D-Bus to activate org.freedesktop.secrets and then tries
// the standard systemd user units of common providers. It never stores a key
// in plain text.

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <libsecret/secret.h>

#include <cstring>
#include <sstream>
#include <string>

namespace {

constexpr const char* kServiceName = "org.freedesktop.secrets";
constexpr const char* kAccountId = APPLICATION_ID ".secureStore.v1";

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

// Standard systemd user units used by Secret Service providers. Each unit is
// probed with LoadUnit first, so missing providers are skipped quickly.
constexpr const char* kProviderUnits[] = {
    "oo7-daemon.service",
    "gnome-keyring-daemon.service",
    "ksecretd.service",
    "kwalletd6.service",
    "kwalletd5.service",
};

struct DistroInfo {
  std::string id;
  std::string id_like;
  std::string pretty_name;
};

struct ServiceCheck {
  bool ok = false;
  bool dbus_available = false;
  bool activatable = false;
  std::string owner;
  std::string provider;
  std::string message;
};

std::string trim(std::string value) {
  size_t start = 0;
  while (start < value.size() &&
         std::isspace(static_cast<unsigned char>(value[start]))) {
    ++start;
  }
  size_t end = value.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(value[end - 1]))) {
    --end;
  }
  return value.substr(start, end - start);
}

std::string readTextFile(const gchar* path) {
  g_autofree gchar* contents = nullptr;
  if (!g_file_get_contents(path, &contents, nullptr, nullptr) ||
      contents == nullptr) {
    return {};
  }
  return std::string(contents);
}

DistroInfo detectDistro() {
  DistroInfo info;
  std::istringstream stream(readTextFile("/etc/os-release"));
  std::string line;
  while (std::getline(stream, line)) {
    const size_t equals = line.find('=');
    if (equals == std::string::npos) continue;
    const std::string key = line.substr(0, equals);
    std::string value = line.substr(equals + 1);
    if (value.size() >= 2 &&
        ((value.front() == '"' && value.back() == '"') ||
         (value.front() == '\'' && value.back() == '\''))) {
      value = value.substr(1, value.size() - 2);
    }
    if (key == "ID") {
      info.id = value;
    } else if (key == "ID_LIKE") {
      info.id_like = value;
    } else if (key == "PRETTY_NAME") {
      info.pretty_name = value;
    }
  }
  if (info.pretty_name.empty()) {
    info.pretty_name = info.id.empty() ? "unknown Linux distribution" : info.id;
  }
  return info;
}

std::string desktopEnvironment() {
  const gchar* current = g_getenv("XDG_CURRENT_DESKTOP");
  if (current == nullptr || current[0] == '\0') {
    current = g_getenv("DESKTOP_SESSION");
  }
  const std::string value = current == nullptr ? "" : trim(current);
  return value.empty() ? "unknown desktop" : value;
}

bool containsWord(const std::string& text, const std::string& word) {
  return text.find(word) != std::string::npos;
}

std::string distroFamily(const DistroInfo& distro) {
  const std::string ids =
      distro.id + " " + distro.id_like;
  if (containsWord(ids, "fedora") || containsWord(ids, "rhel") ||
      containsWord(ids, "centos")) {
    return "fedora";
  }
  if (containsWord(ids, "debian") || containsWord(ids, "ubuntu") ||
      containsWord(ids, "mint")) {
    return "debian";
  }
  if (containsWord(ids, "arch") || containsWord(ids, "manjaro")) {
    return "arch";
  }
  if (containsWord(ids, "suse")) return "suse";
  return "generic";
}

std::string recoveryInstructions(
    const DistroInfo& distro,
    const std::string& desktop,
    bool dbusAvailable,
    bool activatable) {
  std::string out;
  if (!dbusAvailable) {
    out +=
        "Start Amethyst Ecos from your desktop session, or set "
        "DBUS_SESSION_BUS_ADDRESS so a session D-Bus is available.";
    return out;
  }
  out += "Desktop: " + desktop + "\n";
  out += "Distribution: " + distro.pretty_name + "\n";
  out += "Secret Service D-Bus name: not running";
  out += activatable ? " (activatable)\n\n" : " (not activatable)\n\n";
  out +=
      "Install or start a Freedesktop Secret Service provider, then click "
      "Try again.\n\n";

  const std::string family = distroFamily(distro);
  if (family == "fedora") {
    out +=
        "  Fedora / RHEL: sudo dnf install oo7-daemon\n"
        "    systemctl --user enable --now oo7-daemon.service\n";
  } else if (family == "debian") {
    out +=
        "  Ubuntu / Debian / Mint / Pop!_OS: "
        "sudo apt install gnome-keyring libsecret-1-0\n"
        "    Then log out and log in again.\n";
  } else if (family == "arch") {
    out +=
        "  Arch / Manjaro: sudo pacman -S gnome-keyring libsecret\n"
        "    Then log out and log in again.\n";
  } else if (family == "suse") {
    out +=
        "  openSUSE: sudo zypper install gnome-keyring libsecret-1\n"
        "    Then log out and log in again.\n";
  }
  out +=
      "\nOther distributions:\n"
      "  Debian/Ubuntu family: sudo apt install gnome-keyring libsecret-1-0\n"
      "  Arch/Manjaro:         sudo pacman -S gnome-keyring libsecret\n"
      "  openSUSE:             sudo zypper install gnome-keyring libsecret-1\n"
      "  Fedora/RHEL:          sudo dnf install oo7-daemon  (or gnome-keyring)\n"
      "\nDesktop notes:\n"
      "  GNOME, Cinnamon, MATE: GNOME Keyring usually starts with the session.\n"
      "    Unlock the login keyring in Passwords and Keys if it is locked.\n"
      "  XFCE: no keyring starts by default. Install gnome-keyring or "
      "oo7-daemon\n"
      "    and start or enable it for your user session.\n"
      "  KDE Plasma: KWallet can provide Secret Service when its keyring is\n"
      "    unlocked. If it does not, install gnome-keyring or oo7-daemon.\n"
      "\nAmethyst Ecos never writes its private device key to a plain file.";
  return out;
}

GVariant* callBus(GDBusConnection* bus,
                  const gchar* destination,
                  const gchar* path,
                  const gchar* interface_name,
                  const gchar* method,
                  GVariant* parameters,
                  const GVariantType* reply_type,
                  gint timeout_ms) {
  g_autoptr(GError) error = nullptr;
  return g_dbus_connection_call_sync(
      bus, destination, path, interface_name, method, parameters, reply_type,
      G_DBUS_CALL_FLAGS_NONE, timeout_ms, nullptr, &error);
}

bool nameHasOwner(GDBusConnection* bus, const gchar* name) {
  g_autoptr(GVariant) reply = callBus(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "NameHasOwner", g_variant_new("(s)", name),
      G_VARIANT_TYPE("(b)"), 1500);
  if (reply == nullptr) return false;
  gboolean owned = FALSE;
  g_variant_get(reply, "(b)", &owned);
  return owned == TRUE;
}

std::string nameOwner(GDBusConnection* bus, const gchar* name) {
  g_autoptr(GVariant) reply = callBus(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "GetNameOwner", g_variant_new("(s)", name),
      G_VARIANT_TYPE("(s)"), 1500);
  if (reply == nullptr) return {};
  const gchar* owner = nullptr;
  g_variant_get(reply, "(&s)", &owner);
  return owner != nullptr ? std::string(owner) : std::string();
}

bool serviceIsActivatable(GDBusConnection* bus) {
  g_autoptr(GVariant) reply = callBus(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "ListActivatableNames", nullptr,
      G_VARIANT_TYPE("(as)"), 1500);
  if (reply == nullptr) return false;
  g_auto(GStrv) names = nullptr;
  g_variant_get(reply, "(^as)", &names);
  if (names == nullptr) return false;
  for (gchar** item = names; *item != nullptr; ++item) {
    if (std::strcmp(*item, kServiceName) == 0) return true;
  }
  return false;
}

std::string providerForOwner(GDBusConnection* bus, const std::string& owner) {
  g_autoptr(GVariant) reply = callBus(
      bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "GetConnectionUnixProcessID",
      g_variant_new("(s)", owner.c_str()), G_VARIANT_TYPE("(u)"), 1500);
  if (reply == nullptr) return "unknown provider";
  guint32 pid = 0;
  g_variant_get(reply, "(u)", &pid);
  if (pid == 0) return "unknown provider";
  g_autofree gchar* comm_path =
      g_strdup_printf("/proc/%u/comm", static_cast<unsigned>(pid));
  const std::string comm = trim(readTextFile(comm_path));
  if (!comm.empty()) return comm;
  g_autofree gchar* exe_path =
      g_strdup_printf("/proc/%u/exe", static_cast<unsigned>(pid));
  g_autofree gchar* exe = g_file_read_link(exe_path, nullptr);
  if (exe != nullptr) {
    std::string name = exe;
    const size_t slash = name.find_last_of('/');
    if (slash != std::string::npos) name = name.substr(slash + 1);
    if (!name.empty()) return name;
  }
  return "unknown provider";
}

bool waitForOwner(GDBusConnection* bus, int attempts, guint delay_ms) {
  for (int i = 0; i < attempts; ++i) {
    if (nameHasOwner(bus, kServiceName)) return true;
    g_usleep(delay_ms * 1000);
  }
  return nameHasOwner(bus, kServiceName);
}

bool startSystemdProvider(GDBusConnection* bus) {
  // Without a systemd user manager there is nothing to start here; D-Bus
  // activation above already covered providers that use .service files.
  if (!nameHasOwner(bus, "org.freedesktop.systemd1")) return false;
  for (const char* unit : kProviderUnits) {
    g_autoptr(GVariant) loaded = callBus(
        bus, "org.freedesktop.systemd1", "/org/freedesktop/systemd1",
        "org.freedesktop.systemd1.Manager", "LoadUnit",
        g_variant_new("(s)", unit), G_VARIANT_TYPE("(o)"), 700);
    if (loaded == nullptr) continue;
    g_autoptr(GVariant) started = callBus(
        bus, "org.freedesktop.systemd1", "/org/freedesktop/systemd1",
        "org.freedesktop.systemd1.Manager", "StartUnit",
        g_variant_new("(ss)", unit, "replace"), G_VARIANT_TYPE("(o)"), 6000);
    if (started == nullptr) continue;
    if (waitForOwner(bus, 40, 100)) return true;
  }
  return false;
}

void logUnavailableOnce() {
  static bool logged = false;
  if (logged) return;
  logged = true;
  g_message(
      "amethystecos secure store: Secret Service unavailable; using the "
      "encrypted local fallback when possible");
}

ServiceCheck checkSecretService() {
  ServiceCheck result;
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  const DistroInfo distro = detectDistro();
  const std::string desktop = desktopEnvironment();
  if (bus == nullptr) {
    result.message =
        "No D-Bus session bus is available. " +
        recoveryInstructions(distro, desktop, false, false);
    return result;
  }
  result.dbus_available = true;

  std::string owner = nameOwner(bus, kServiceName);
  if (owner.empty()) {
    result.activatable = serviceIsActivatable(bus);
    if (result.activatable) {
      // D-Bus activation covers providers with a standard .service file
      // (GNOME Keyring, KWallet, KeePassXC and similar).
      g_autoptr(GVariant) started = callBus(
          bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
          "org.freedesktop.DBus", "StartServiceByName",
          g_variant_new("(su)", kServiceName, static_cast<guint32>(0)),
          G_VARIANT_TYPE("(u)"), 4000);
      (void)started;
      if (waitForOwner(bus, 30, 100)) owner = nameOwner(bus, kServiceName);
    }
  }
  if (owner.empty()) {
    // Fedora and some Arch/openSUSE packages ship the provider as a systemd
    // user unit instead of a D-Bus activation file. Start an installed unit
    // for the current user without needing root.
    if (startSystemdProvider(bus)) owner = nameOwner(bus, kServiceName);
  }

  if (!owner.empty()) {
    result.ok = true;
    result.owner = owner;
    result.provider = providerForOwner(bus, owner);
    static bool provider_logged = false;
    if (!provider_logged) {
      g_message("amethystecos secure store: using %s",
                result.provider.c_str());
      provider_logged = true;
    }
    return result;
  }

  result.activatable = result.activatable || serviceIsActivatable(bus);
  result.message =
      "The desktop Secret Service (org.freedesktop.secrets) is not "
      "available.\n\n" +
      recoveryInstructions(distro, desktop, true, result.activatable);
  return result;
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
        "The login keyring is locked. Unlock it in your desktop keyring "
        "application and try again.");
  }
  g_autofree gchar* safe = g_utf8_make_valid(
      error != nullptr ? error->message : "unknown error", -1);
  g_autofree gchar* message =
      g_strdup_printf("%s failed: %s", context, safe);
  g_warning("amethystecos secure store error: %s", message);
  return errorResponse("SecureStorageUnavailable", message);
}

FlMethodResponse* handleRead(const gchar* key, bool legacy) {
  const ServiceCheck check = checkSecretService();
  if (!check.ok) {
    logUnavailableOnce();
    return errorResponse("SecureStorageUnavailable", check.message.c_str());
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
  const ServiceCheck check = checkSecretService();
  if (!check.ok) {
    logUnavailableOnce();
    return errorResponse("SecureStorageUnavailable", check.message.c_str());
  }

  g_autoptr(GError) error = nullptr;
  gboolean stored = secret_password_store_sync(
      &kItemSchema, SECRET_COLLECTION_DEFAULT, "Amethyst Ecos device key",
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
  const ServiceCheck check = checkSecretService();
  if (!check.ok) {
    logUnavailableOnce();
    return errorResponse("SecureStorageUnavailable", check.message.c_str());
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

void method_call_cb(FlMethodChannel* channel,
                    FlMethodCall* method_call,
                    gpointer user_data) {
  (void)channel;
  (void)user_data;
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  const bool argsIsMap =
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
  const bool needsArgs = std::strcmp(method, "read") == 0 ||
                         std::strcmp(method, "write") == 0 ||
                         std::strcmp(method, "delete") == 0;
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
  const gchar* key =
      (keyValue != nullptr &&
       fl_value_get_type(keyValue) == FL_VALUE_TYPE_STRING)
          ? fl_value_get_string(keyValue)
          : nullptr;
  const gchar* value =
      (valueField != nullptr &&
       fl_value_get_type(valueField) == FL_VALUE_TYPE_STRING)
          ? fl_value_get_string(valueField)
          : nullptr;

  g_autoptr(FlMethodResponse) response = nullptr;
  if (std::strcmp(method, "read") == 0 && key != nullptr) {
    response = handleRead(key, false);
  } else if (std::strcmp(method, "readLegacy") == 0) {
    response = handleRead(nullptr, true);
  } else if (std::strcmp(method, "write") == 0 && key != nullptr &&
             value != nullptr) {
    response = handleWrite(key, value);
  } else if (std::strcmp(method, "delete") == 0 && key != nullptr) {
    response = handleDelete(key);
  } else if (std::strcmp(method, "ping") == 0) {
    const ServiceCheck check = checkSecretService();
    if (check.ok) {
      response = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_bool(TRUE)));
    } else {
      g_autofree gchar* message = g_strdup(check.message.c_str());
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
