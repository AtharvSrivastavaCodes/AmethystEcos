// Native Windows network diagnostics for Amethyst Ecos.
//
// Reports Wi-Fi state and SSID through the WLAN API and the active transport
// through GetAdaptersAddresses. All failures are returned as values; the
// channel never throws across the Flutter engine boundary.

#include "network_info_channel.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <winsock2.h>
#include <windows.h>
#include <iphlpapi.h>
#include <ipifcons.h>
#include <wlanapi.h>

#include <memory>
#include <string>
#include <vector>

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

std::string WideToUtf8(const wchar_t* wide) {
  if (wide == nullptr || wide[0] == L'\0') return {};
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0,
                                         nullptr, nullptr);
  if (size <= 1) return {};
  std::string out(static_cast<size_t>(size - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), size - 1, nullptr,
                        nullptr);
  return out;
}

std::string TransportFromIfType(ULONG type) {
  switch (type) {
    case IF_TYPE_IEEE80211:
      return "wifi";
    case IF_TYPE_ETHERNET_CSMACD:
      return "ethernet";
    case IF_TYPE_PPP:
    case IF_TYPE_TUNNEL:
      return "vpn";
    case IF_TYPE_WWANPP:
    case IF_TYPE_WWANPP2:
      return "cellular";
    default:
      return "other";
  }
}

std::string ActiveTransport() {
  ULONG size = 0;
  DWORD status = ::GetAdaptersAddresses(
      AF_INET,
      GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
          GAA_FLAG_SKIP_DNS_SERVER,
      nullptr, nullptr, &size);
  if (status != ERROR_BUFFER_OVERFLOW || size == 0) return "none";

  std::vector<unsigned char> buffer(size);
  PIP_ADAPTER_ADDRESSES addresses =
      reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buffer.data());
  status = ::GetAdaptersAddresses(
      AF_INET,
      GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
          GAA_FLAG_SKIP_DNS_SERVER,
      nullptr, addresses, &size);
  if (status != NO_ERROR) return "none";

  std::string fallback = "none";
  for (PIP_ADAPTER_ADDRESSES current = addresses; current != nullptr;
       current = current->Next) {
    if (current->OperStatus != IfOperStatusUp) continue;
    if (current->IfType == IF_TYPE_SOFTWARE_LOOPBACK) continue;
    const std::string transport = TransportFromIfType(current->IfType);
    if (transport == "wifi") return "wifi";
    if (fallback == "none") fallback = transport;
  }
  return fallback;
}

EncodableMap QueryWifi() {
  bool available = false;
  bool connected = false;
  std::string ssid;
  std::string interface_name;
  int signal = -1;
  std::string permission = "notRequired";
  std::string state = "unavailable";
  std::string message;

  HANDLE handle = nullptr;
  DWORD negotiated = 0;
  const DWORD open_result = ::WlanOpenHandle(2, nullptr, &negotiated, &handle);
  if (open_result == ERROR_SUCCESS && handle != nullptr) {
    PWLAN_INTERFACE_INFO_LIST list = nullptr;
    if (::WlanEnumInterfaces(handle, nullptr, &list) == ERROR_SUCCESS &&
        list != nullptr) {
      available = list->dwNumberOfItems > 0;
      if (available) state = "disconnected";
      for (DWORD i = 0; i < list->dwNumberOfItems; ++i) {
        WLAN_INTERFACE_INFO& info = list->InterfaceInfo[i];
        if (info.isState != wlan_interface_state_connected) continue;
        interface_name = WideToUtf8(info.strInterfaceDescription);
        DWORD data_size = 0;
        void* data = nullptr;
        const DWORD query = ::WlanQueryInterface(
            handle, &info.InterfaceGuid, wlan_intf_opcode_current_connection,
            nullptr, &data_size, &data, nullptr);
        if (query == ERROR_ACCESS_DENIED) {
          connected = true;
          state = "connected";
          permission = "denied";
          message =
              "Turn on location access for Amethyst Ecos in Windows Settings "
              "to show the Wi-Fi name.";
          break;
        }
        if (query != ERROR_SUCCESS || data == nullptr) continue;
        const PWLAN_CONNECTION_ATTRIBUTES attributes =
            reinterpret_cast<PWLAN_CONNECTION_ATTRIBUTES>(data);
        connected = true;
        state = "connected";
        const DOT11_SSID& dot = attributes->wlanAssociationAttributes.dot11Ssid;
        if (dot.uSSIDLength > 0 &&
            dot.uSSIDLength <= sizeof(dot.ucSSID)) {
          ssid.assign(reinterpret_cast<const char*>(dot.ucSSID),
                      static_cast<size_t>(dot.uSSIDLength));
        }
        signal = static_cast<int>(
            attributes->wlanAssociationAttributes.wlanSignalQuality);
        ::WlanFreeMemory(data);
        break;
      }
      ::WlanFreeMemory(list);
    }
    ::WlanCloseHandle(handle, nullptr);
  }

  if (!available) {
    state = "unavailable";
    permission = "notRequired";
    message = "No Wi-Fi adapter is available on this device.";
  }

  const std::string transport = ActiveTransport();

  EncodableMap map;
  map[EncodableValue("available")] = EncodableValue(available);
  map[EncodableValue("connected")] = EncodableValue(connected);
  map[EncodableValue("ssid")] = ssid.empty() ? EncodableValue()
                                             : EncodableValue(ssid);
  map[EncodableValue("interface")] =
      interface_name.empty() ? EncodableValue()
                             : EncodableValue(interface_name);
  map[EncodableValue("signal")] =
      signal >= 0 ? EncodableValue(signal) : EncodableValue();
  map[EncodableValue("transport")] = EncodableValue(transport);
  map[EncodableValue("permission")] = EncodableValue(permission);
  map[EncodableValue("state")] = EncodableValue(state);
  map[EncodableValue("message")] =
      message.empty() ? EncodableValue() : EncodableValue(message);
  return map;
}

}  // namespace

void RegisterNetworkInfoChannel(flutter::BinaryMessenger* messenger) {
  auto* channel =
      new flutter::MethodChannel<flutter::EncodableValue>(
          messenger, "io.amethystecos/network_info",
          &flutter::StandardMethodCodec::GetInstance());
  channel->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "wifiInfo") {
          result->Success(EncodableValue(QueryWifi()));
        } else if (call.method_name() == "requestWifiPermission") {
          result->Success(EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });
}
