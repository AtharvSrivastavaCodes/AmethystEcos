// Native Linux network diagnostics for Amethyst Ecos.
//
// Reads Wi-Fi state and SSID from NetworkManager over the system D-Bus. When
// NetworkManager is absent, it falls back to sysfs so a wireless interface is
// still detected. All failures become plain result values; the channel never
// aborts the app.

#include <arpa/inet.h>
#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <sys/socket.h>

#include <cstdint>
#include <cstring>
#include <string>

namespace {

constexpr const char* kNetworkManager = "org.freedesktop.NetworkManager";
constexpr const char* kNetworkManagerPath = "/org/freedesktop/NetworkManager";
constexpr const char* kDeviceInterface = "org.freedesktop.NetworkManager.Device";
constexpr const char* kAccessPointInterface =
    "org.freedesktop.NetworkManager.AccessPoint";
constexpr const char* kPropertiesInterface = "org.freedesktop.DBus.Properties";
constexpr guint32 kNmDeviceTypeEthernet = 1;
constexpr guint32 kNmDeviceTypeWifi = 2;
constexpr guint32 kNmDeviceTypeModem = 8;
constexpr guint32 kNmDeviceStateActivated = 100;

struct WifiReport {
  bool available = false;
  bool connected = false;
  std::string ssid;
  std::string interface_name;
  int signal = -1;
  std::string transport = "none";
  std::string permission = "granted";
  std::string state = "unavailable";
  std::string message;
};

GVariant* callSync(GDBusConnection* bus, const gchar* bus_name,
                   const gchar* object_path, const gchar* interface_name,
                   const gchar* method, GVariant* parameters,
                   const GVariantType* reply_type) {
  g_autoptr(GError) error = nullptr;
  return g_dbus_connection_call_sync(
      bus, bus_name, object_path, interface_name, method, parameters,
      reply_type, G_DBUS_CALL_FLAGS_NONE, 1500, nullptr, &error);
}

gboolean nameHasOwner(GDBusConnection* bus, const gchar* name) {
  g_autoptr(GVariant) reply =
      callSync(bus, "org.freedesktop.DBus", "/org/freedesktop/DBus",
               "org.freedesktop.DBus", "NameHasOwner",
               g_variant_new("(s)", name), G_VARIANT_TYPE("(b)"));
  if (reply == nullptr) return FALSE;
  gboolean owned = FALSE;
  g_variant_get(reply, "(b)", &owned);
  return owned;
}

GVariant* getProperty(GDBusConnection* bus, const gchar* bus_name,
                      const gchar* object_path, const gchar* interface_name,
                      const gchar* property_name) {
  g_autoptr(GVariant) reply = callSync(
      bus, bus_name, object_path, kPropertiesInterface, "Get",
      g_variant_new("(ss)", interface_name, property_name),
      G_VARIANT_TYPE("(v)"));
  if (reply == nullptr) return nullptr;
  GVariant* value = nullptr;
  g_variant_get(reply, "(v)", &value);
  return value;
}

bool getUint32Property(GDBusConnection* bus, const gchar* path,
                       const gchar* interface_name, const gchar* property,
                       guint32* out) {
  g_autoptr(GVariant) value =
      getProperty(bus, kNetworkManager, path, interface_name, property);
  if (value == nullptr) return false;
  if (!g_variant_is_of_type(value, G_VARIANT_TYPE_UINT32)) return false;
  *out = g_variant_get_uint32(value);
  return true;
}

std::string getStringProperty(GDBusConnection* bus, const gchar* path,
                              const gchar* interface_name,
                              const gchar* property) {
  g_autoptr(GVariant) value =
      getProperty(bus, kNetworkManager, path, interface_name, property);
  if (value == nullptr) return {};
  if (!g_variant_is_of_type(value, G_VARIANT_TYPE_STRING)) return {};
  const gchar* text = g_variant_get_string(value, nullptr);
  return text != nullptr ? std::string(text) : std::string();
}

std::string getObjectPathProperty(GDBusConnection* bus, const gchar* path,
                                  const gchar* interface_name,
                                  const gchar* property) {
  g_autoptr(GVariant) value =
      getProperty(bus, kNetworkManager, path, interface_name, property);
  if (value == nullptr) return {};
  if (!g_variant_is_of_type(value, G_VARIANT_TYPE_OBJECT_PATH)) return {};
  const gchar* text = g_variant_get_string(value, nullptr);
  return text != nullptr ? std::string(text) : std::string();
}

std::string runCommand(const gchar* const* argv) {
  gchar* output = nullptr;
  gint status = 0;
  if (!g_spawn_sync(nullptr, const_cast<gchar**>(argv), nullptr,
                    G_SPAWN_SEARCH_PATH, nullptr, nullptr, &output, nullptr,
                    &status, nullptr)) {
    return {};
  }
  std::string result = output != nullptr ? output : "";
  g_free(output);
  if (!g_spawn_check_wait_status(status, nullptr)) result.clear();
  if (!result.empty() && result.back() == '\n') result.pop_back();
  return result;
}

// Reads the SSID from command-line tools used on systems without
// NetworkManager (wireless-tools `iwgetid` or `iw`).
std::string readSsidFromTools(const gchar* interface_name) {
  const gchar* iwgetid_argv[] = {"iwgetid", "-r", interface_name, nullptr};
  std::string ssid = runCommand(iwgetid_argv);
  if (!ssid.empty()) return ssid;

  const gchar* iw_argv[] = {"iw", "dev", interface_name, "link", nullptr};
  const std::string output = runCommand(iw_argv);
  const std::string marker = "SSID:";
  const size_t pos = output.find(marker);
  if (pos == std::string::npos) return {};
  size_t start = pos + marker.size();
  while (start < output.size() && output[start] == ' ') ++start;
  size_t end = output.find('\n', start);
  if (end == std::string::npos) end = output.size();
  std::string value = output.substr(start, end - start);
  while (!value.empty() && (value.back() == ' ' || value.back() == '\r')) {
    value.pop_back();
  }
  return value;
}

bool readSysfsWifi(WifiReport* report) {
  GDir* net = g_dir_open("/sys/class/net", 0, nullptr);
  if (net == nullptr) return false;
  bool found = false;
  const gchar* name = nullptr;
  while ((name = g_dir_read_name(net)) != nullptr) {
    if (strcmp(name, "lo") == 0) continue;
    g_autofree gchar* base = g_build_filename("/sys/class/net", name, nullptr);
    g_autofree gchar* wireless =
        g_build_filename(base, "wireless", nullptr);
    g_autofree gchar* phy = g_build_filename(base, "phy80211", nullptr);
    if (!g_file_test(wireless, G_FILE_TEST_IS_DIR) &&
        !g_file_test(phy, G_FILE_TEST_IS_DIR)) {
      continue;
    }
    found = true;
    report->available = true;
    report->interface_name = name;
    bool up = false;
    g_autofree gchar* state_file =
        g_build_filename(base, "operstate", nullptr);
    g_autofree gchar* contents = nullptr;
    if (g_file_get_contents(state_file, &contents, nullptr, nullptr) &&
        contents != nullptr) {
      g_strstrip(contents);
      up = strcmp(contents, "up") == 0;
    }
    if (up) {
      report->connected = true;
      report->transport = "wifi";
      report->state = "connected";
      report->ssid = readSsidFromTools(name);
      if (report->ssid.empty()) {
        report->message =
            "Wi-Fi name is not available. Start NetworkManager, or install "
            "wireless-tools (iwgetid) or iw, to show it.";
      }
    } else {
      report->state = "disconnected";
    }
    break;
  }
  g_dir_close(net);
  return found;
}

WifiReport queryNetworkManager(GDBusConnection* bus) {
  WifiReport report;
  g_autoptr(GVariant) devices_reply = callSync(
      bus, kNetworkManager, kNetworkManagerPath, kNetworkManager, "GetDevices",
      nullptr, G_VARIANT_TYPE("(ao)"));
  if (devices_reply == nullptr) return report;

  g_auto(GStrv) devices = nullptr;
  g_variant_get(devices_reply, "(^ao)", &devices);
  if (devices == nullptr) return report;

  for (gchar** item = devices; *item != nullptr; ++item) {
    const gchar* path = *item;
    guint32 device_type = 0;
    if (!getUint32Property(bus, path, kDeviceInterface, "DeviceType",
                           &device_type)) {
      continue;
    }
    guint32 device_state = 0;
    const bool has_state =
        getUint32Property(bus, path, kDeviceInterface, "State", &device_state);
    const bool activated = has_state && device_state == kNmDeviceStateActivated;
    const std::string iface =
        getStringProperty(bus, path, kDeviceInterface, "Interface");

    if (device_type == kNmDeviceTypeWifi) {
      report.available = true;
      if (report.state == "unavailable") report.state = "disconnected";
      if (!activated) continue;
      report.connected = true;
      report.transport = "wifi";
      report.state = "connected";
      if (!iface.empty()) report.interface_name = iface;
      const std::string ap_path =
          getObjectPathProperty(bus, path, kDeviceInterface, "ActiveAccessPoint");
      if (!ap_path.empty() && ap_path != "/") {
        g_autoptr(GVariant) ssid_value = getProperty(
            bus, kNetworkManager, ap_path.c_str(), kAccessPointInterface,
            "Ssid");
        if (ssid_value != nullptr &&
            g_variant_is_of_type(ssid_value, G_VARIANT_TYPE_BYTESTRING)) {
          gsize length = 0;
          const guint8* bytes = static_cast<const guint8*>(
              g_variant_get_fixed_array(ssid_value, &length, sizeof(guint8)));
          if (bytes != nullptr && length > 0 && length < 128) {
            report.ssid.assign(reinterpret_cast<const char*>(bytes), length);
          }
        }
        g_autoptr(GVariant) strength_value = getProperty(
            bus, kNetworkManager, ap_path.c_str(), kAccessPointInterface,
            "Strength");
        if (strength_value != nullptr &&
            g_variant_is_of_type(strength_value, G_VARIANT_TYPE_BYTE)) {
          report.signal = static_cast<int>(g_variant_get_byte(strength_value));
        }
      }
      break;
    }

    if (activated) {
      if (report.transport == "none") {
        if (device_type == kNmDeviceTypeEthernet) {
          report.transport = "ethernet";
        } else if (device_type == kNmDeviceTypeModem) {
          report.transport = "cellular";
        } else {
          report.transport = "other";
        }
      }
      if (report.interface_name.empty() && !iface.empty()) {
        report.interface_name = iface;
      }
    }
  }

  if (!report.available) {
    report.state = "unavailable";
    report.message =
        "No Wi-Fi adapter was found through NetworkManager. Wired and other "
        "connections still work.";
  }
  return report;
}

WifiReport QueryWifi() {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SYSTEM, nullptr, &error);
  if (bus != nullptr && nameHasOwner(bus, kNetworkManager)) {
    WifiReport report = queryNetworkManager(bus);
    if (report.available || report.transport != "none") return report;
  }

  WifiReport fallback;
  if (readSysfsWifi(&fallback)) return fallback;
  fallback.state = "unavailable";
  fallback.message =
      "No Wi-Fi adapter was found. Install and start NetworkManager to show "
      "the Wi-Fi name.";
  return fallback;
}

FlValue* buildWifiValue() {
  const WifiReport report = QueryWifi();
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "available", fl_value_new_bool(report.available));
  fl_value_set_string_take(map, "connected", fl_value_new_bool(report.connected));
  fl_value_set_string_take(
      map, "ssid",
      report.ssid.empty() ? fl_value_new_null()
                          : fl_value_new_string(report.ssid.c_str()));
  fl_value_set_string_take(
      map, "interface",
      report.interface_name.empty()
          ? fl_value_new_null()
          : fl_value_new_string(report.interface_name.c_str()));
  fl_value_set_string_take(
      map, "signal",
      report.signal >= 0 ? fl_value_new_int(report.signal) : fl_value_new_null());
  fl_value_set_string_take(map, "transport",
                           fl_value_new_string(report.transport.c_str()));
  fl_value_set_string_take(map, "permission",
                           fl_value_new_string(report.permission.c_str()));
  fl_value_set_string_take(map, "state",
                           fl_value_new_string(report.state.c_str()));
  fl_value_set_string_take(
      map, "message",
      report.message.empty() ? fl_value_new_null()
                             : fl_value_new_string(report.message.c_str()));
  return map;
}

// Returns the active IPv4 interfaces with their real netmask and broadcast
// address. The Dart side uses this to send discovery broadcasts to the correct
// subnet and to probe unicast addresses when a firewall drops broadcasts.
FlValue* buildInterfacesValue() {
  FlValue* list = fl_value_new_list();
  struct ifaddrs* ifaddr = nullptr;
  if (getifaddrs(&ifaddr) != 0) return list;
  for (struct ifaddrs* ifa = ifaddr; ifa != nullptr; ifa = ifa->ifa_next) {
    if (ifa->ifa_addr == nullptr || ifa->ifa_name == nullptr) continue;
    if (ifa->ifa_addr->sa_family != AF_INET) continue;
    if ((ifa->ifa_flags & IFF_LOOPBACK) != 0) continue;
    if ((ifa->ifa_flags & IFF_UP) == 0) continue;
    auto* sin = reinterpret_cast<struct sockaddr_in*>(ifa->ifa_addr);
    char address[INET_ADDRSTRLEN] = {0};
    if (inet_ntop(AF_INET, &sin->sin_addr, address, sizeof(address)) ==
        nullptr) {
      continue;
    }
    char netmask[INET_ADDRSTRLEN] = {0};
    bool has_mask = false;
    if (ifa->ifa_netmask != nullptr) {
      auto* mask = reinterpret_cast<struct sockaddr_in*>(ifa->ifa_netmask);
      if (inet_ntop(AF_INET, &mask->sin_addr, netmask, sizeof(netmask)) !=
          nullptr) {
        has_mask = true;
      }
    }
    char broadcast[INET_ADDRSTRLEN] = {0};
    if (has_mask && (ifa->ifa_flags & IFF_BROADCAST) != 0) {
      auto* mask = reinterpret_cast<struct sockaddr_in*>(ifa->ifa_netmask);
      const uint32_t host = ntohl(sin->sin_addr.s_addr);
      const uint32_t netmask_bits = ntohl(mask->sin_addr.s_addr);
      struct in_addr broadcast_addr;
      broadcast_addr.s_addr = htonl(host | ~netmask_bits);
      inet_ntop(AF_INET, &broadcast_addr, broadcast, sizeof(broadcast));
    }

    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "name", fl_value_new_string(ifa->ifa_name));
    fl_value_set_string_take(map, "address",
                             fl_value_new_string(address));
    fl_value_set_string_take(
        map, "netmask",
        has_mask ? fl_value_new_string(netmask) : fl_value_new_null());
    fl_value_set_string_take(
        map, "broadcast",
        broadcast[0] != '\0' ? fl_value_new_string(broadcast)
                             : fl_value_new_null());
    fl_value_set_string_take(map, "pointToPoint",
                             fl_value_new_bool((ifa->ifa_flags &
                                                IFF_POINTOPOINT) != 0));
    fl_value_set_string_take(map, "multicast",
                             fl_value_new_bool((ifa->ifa_flags &
                                                IFF_MULTICAST) != 0));
    fl_value_append_take(list, map);
  }
  freeifaddrs(ifaddr);
  return list;
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  (void)channel;
  (void)user_data;
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "wifiInfo") == 0) {
    response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(buildWifiValue()));
  } else if (strcmp(method, "interfaces") == 0) {
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(buildInterfacesValue()));
  } else if (strcmp(method, "requestWifiPermission") == 0) {
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

}  // namespace

void amethyst_network_info_register(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      messenger, "io.amethystecos/network_info", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr,
                                            nullptr);
}
