package io.amethystecos.app

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "io.amethystecos/network_info"
    private val shareChannelName = "io.amethystecos/share"
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var shareChannel: MethodChannel? = null
    private val pendingSharedFiles = mutableListOf<Map<String, Any?>>()

    override fun onCreate(savedInstanceState: Bundle?) {
        // Copy shared files before Flutter starts so a cold start never loses
        // the incoming content URI. A recreated activity skips its old intent.
        if (savedInstanceState == null) {
            pendingSharedFiles.addAll(collectSharedFiles(intent))
        }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val files = collectSharedFiles(intent)
        if (files.isEmpty()) return
        pendingSharedFiles.addAll(files)
        shareChannel?.invokeMethod("onSharedFiles", null)
    }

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
        shareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            shareChannelName,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeSharedFiles" -> {
                        val files = ArrayList(pendingSharedFiles)
                        pendingSharedFiles.clear()
                        result.success(files)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Copies shared content URIs into app cache so later reads need no grant. */
    private fun collectSharedFiles(intent: Intent?): List<Map<String, Any?>> {
        if (intent == null) return emptyList()
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return emptyList()
        }
        val uris = mutableListOf<Uri>()
        val clip = intent.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index).uri?.let { uris.add(it) }
            }
        }
        if (uris.isEmpty()) {
            if (action == Intent.ACTION_SEND) {
                extrasSingleUri(intent)?.let { uris.add(it) }
            } else {
                uris.addAll(extrasMultipleUris(intent))
            }
        }
        val inbox = File(cacheDir, "shared_inbox")
        val copied = mutableListOf<Map<String, Any?>>()
        var index = 0
        for (uri in uris.distinct()) {
            try {
                val name = safeDisplayName(displayName(uri))
                val folder = File(
                    inbox,
                    "${System.currentTimeMillis()}_${index}",
                )
                if (!folder.exists() && !folder.mkdirs()) {
                    Log.w(TAG, "Could not create the shared inbox folder")
                    continue
                }
                val destination = File(folder, name)
                val input = contentResolver.openInputStream(uri)
                if (input == null) {
                    Log.w(TAG, "The shared provider returned no data")
                    continue
                }
                input.use { source ->
                    FileOutputStream(destination).use { target ->
                        source.copyTo(target)
                    }
                }
                val mime = contentResolver.getType(uri) ?: intent.type
                copied.add(
                    mapOf(
                        "path" to destination.absolutePath,
                        "name" to name,
                        "mimeType" to mime,
                    ),
                )
                index++
            } catch (error: Exception) {
                Log.w(TAG, "Could not copy a shared file: ${error.message}")
            }
        }
        return copied
    }

    @Suppress("DEPRECATION")
    private fun extrasSingleUri(intent: Intent): Uri? =
        intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun extrasMultipleUris(intent: Intent): List<Uri> =
        intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM) ?: emptyList()

    private fun displayName(uri: Uri): String {
        var name: String? = null
        try {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (column >= 0) name = cursor.getString(column)
                }
            }
        } catch (_: Exception) {
            // Fall back to the URI segment below.
        }
        val raw = name?.takeIf { it.isNotBlank() }
            ?: uri.lastPathSegment
            ?: "shared-file"
        return raw.substringAfterLast('/').substringAfterLast('\\')
    }

    private fun safeDisplayName(raw: String): String {
        val forbidden = "\\/:*?\"<>|"
        val cleaned = StringBuilder()
        for (ch in raw) {
            if (ch.code < 0x20 || ch.code == 0x7F || forbidden.contains(ch)) {
                cleaned.append('_')
            } else {
                cleaned.append(ch)
            }
        }
        var name = cleaned.toString().trim().trim('.')
        if (name.isEmpty()) name = "shared-file"
        if (name.length > 120) {
            val dot = name.lastIndexOf('.')
            name = if (dot > 0 && name.length - dot <= 12) {
                name.substring(0, 120 - (name.length - dot)) + name.substring(dot)
            } else {
                name.substring(0, 120)
            }
        }
        return name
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
        private const val TAG = "AmethystEcos"
    }
}
