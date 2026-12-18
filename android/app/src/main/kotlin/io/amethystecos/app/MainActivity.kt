package io.amethystecos.app

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "io.amethystecos/network_info"
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "wifiInfo" -> result.success(wifiInfo())
                    "requestWifiPermission" -> requestWifiPermission(result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun requiredWifiPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
                Manifest.permission.NEARBY_WIFI_DEVICES,
            )
        } else {
            arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            )
        }
    }

    private fun hasWifiPermission(): Boolean {
        val fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        if (!fine) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return checkSelfPermission(Manifest.permission.NEARBY_WIFI_DEVICES) ==
                PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun requestWifiPermission(result: MethodChannel.Result) {
        if (hasWifiPermission()) {
            result.success(true)
            return
        }
        val pending = pendingPermissionResult
        if (pending != null) {
            pending.success(false)
        }
        pendingPermissionResult = result
        requestPermissions(requiredWifiPermissions(), PERMISSION_REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != PERMISSION_REQUEST_CODE) return
        val pending = pendingPermissionResult
        pendingPermissionResult = null
        pending?.success(hasWifiPermission())
    }

    private fun locationServicesEnabled(): Boolean {
        return try {
            val manager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                manager?.isLocationEnabled ?: true
            } else {
                @Suppress("DEPRECATION")
                val providers = manager?.getProviders(true) ?: emptyList()
                providers.isNotEmpty()
            }
        } catch (_: Exception) {
            true
        }
    }

    private fun wifiInfo(): Map<String, Any?> {
        var transport = "none"
        var networkIsWifi = false
        var interfaceName: String? = null
        try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val network = cm?.activeNetwork
            val caps = if (network != null) cm?.getNetworkCapabilities(network) else null
            if (caps != null) {
                networkIsWifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                transport = when {
                    networkIsWifi -> "wifi"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
                    else -> "other"
                }
                interfaceName = cm?.getLinkProperties(network)?.interfaceName
            }
        } catch (_: Exception) {
            // Keep the defaults; the WifiManager section below still runs.
        }

        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        val permission = hasWifiPermission()
        val locationEnabled = locationServicesEnabled()
        val available = try {
            applicationContext.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI) ||
                wm != null
        } catch (_: Exception) {
            wm != null
        }

        var state = if (networkIsWifi) "connected" else "disconnected"
        var ssid: String? = null
        var signal: Int? = null
        var message: String? = null

        val wifiEnabled = try {
            wm?.isWifiEnabled == true
        } catch (_: Exception) {
            false
        }

        if (networkIsWifi || wifiEnabled) {
            if (!permission) {
                message = "Allow nearby Wi-Fi permission to show the Wi-Fi name."
                if (!networkIsWifi) state = "permissionDenied"
            } else {
                try {
                    val info = wm?.connectionInfo
                    if (info != null) {
                        val raw = info.ssid
                        if (!raw.isNullOrEmpty() && raw != "<unknown ssid>") {
                            ssid = raw.trim('"').ifEmpty { null }
                        }
                        val rssi = info.rssi
                        if (rssi in -100..-1) {
                            signal = (((rssi + 100) * 100) / 70).coerceIn(0, 100)
                        }
                    }
                    if (networkIsWifi && ssid == null && !locationEnabled) {
                        message = "Turn on location services to show the Wi-Fi name."
                    }
                } catch (_: SecurityException) {
                    message = "Android denied access to the Wi-Fi name."
                    if (!networkIsWifi) state = "permissionDenied"
                } catch (_: Exception) {
                    // Keep the connection state even when details fail.
                }
            }
        }

        if (!available) {
            state = "unavailable"
            message = message ?: "No Wi-Fi adapter is available on this device."
        } else if (!networkIsWifi && !wifiEnabled) {
            state = "disconnected"
        }

        return mapOf(
            "available" to available,
            "connected" to networkIsWifi,
            "ssid" to ssid,
            "interface" to interfaceName,
            "signal" to signal,
            "transport" to transport,
            "permission" to if (permission) "granted" else "denied",
            "state" to state,
            "message" to message,
        )
    }

    override fun onDestroy() {
        val pending = pendingPermissionResult
        pendingPermissionResult = null
        pending?.success(false)
        super.onDestroy()
    }

    companion object {
        private const val PERMISSION_REQUEST_CODE = 45231
    }
}
