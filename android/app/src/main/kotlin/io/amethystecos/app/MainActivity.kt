package io.amethystecos.app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.ContentValues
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
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "io.amethystecos/network_info"
    private val shareChannelName = "io.amethystecos/share"
    private val storageChannelName = "io.amethystecos/storage"
    private val notificationsChannelName = "io.amethystecos/notifications"
    private val fileOpenChannelName = "io.amethystecos/file_open"

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingNotificationResult: MethodChannel.Result? = null
    private var shareChannel: MethodChannel? = null
    private var notificationChannel: MethodChannel? = null
    private var pendingRoute: String? = null
    private val pendingSharedFiles = mutableListOf<Map<String, Any?>>()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        // Copy shared files before Flutter starts so a cold start never loses
        // the incoming content URI. A recreated activity skips its old intent.
        if (savedInstanceState == null) {
            pendingSharedFiles.addAll(collectSharedFiles(intent))
            pendingRoute = intent?.getStringExtra(EXTRA_ROUTE)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.getStringExtra(EXTRA_ROUTE)?.let { route ->
            pendingRoute = route
            notificationChannel?.invokeMethod("onNotificationRoute", route)
        }
        if (!isShareIntent(intent)) return
        // With launchMode="singleTask" the running activity receives the
        // shared files here instead of a second task. Copying runs off the
        // main thread so a large file never freezes the UI.
        val sharedIntent = intent
        Thread {
            val files = collectSharedFiles(sharedIntent)
            if (files.isEmpty()) return@Thread
            mainHandler.post {
                pendingSharedFiles.addAll(files)
                shareChannel?.invokeMethod("onSharedFiles", null)
            }
        }.start()
    }

    private fun isShareIntent(intent: Intent?): Boolean {
        val action = intent?.action ?: return false
        return action == Intent.ACTION_SEND || action == Intent.ACTION_SEND_MULTIPLE
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "wifiInfo" -> result.success(wifiInfo())
                    "requestWifiPermission" -> requestWifiPermission(result)
                    else -> result.notImplemented()
                }
            }
        shareChannel = MethodChannel(messenger, shareChannelName).also { channel ->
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
        MethodChannel(messenger, storageChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "downloadsPath" -> {
                        try {
                            result.success(
                                Environment.getExternalStoragePublicDirectory(
                                    Environment.DIRECTORY_DOWNLOADS,
                                ).absolutePath,
                            )
                        } catch (error: Exception) {
                            result.error("storage", error.message, null)
                        }
                    }
                    "saveToDownloads" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val name = call.argument<String>("name")
                        val mimeType = call.argument<String>("mimeType")
                        if (sourcePath == null || name == null) {
                            result.error("invalid", "Missing file name or path.", null)
                            return@setMethodCallHandler
                        }
                        Thread {
                            try {
                                val location = saveToDownloads(sourcePath, name, mimeType)
                                mainHandler.post { result.success(location) }
                            } catch (error: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "save",
                                        error.message ?: "Could not save the file.",
                                        null,
                                    )
                                }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(messenger, fileOpenChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "open" -> {
                        val path = call.argument<String>("path") ?: ""
                        val mimeType = call.argument<String>("mimeType")
                        val error = openFile(path, mimeType)
                        result.success(error)
                    }
                    else -> result.notImplemented()
                }
            }
        notificationChannel = MethodChannel(
            messenger,
            notificationsChannelName,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> requestNotificationPermission(result)
                    "consumeRoute" -> {
                        val route = pendingRoute
                        pendingRoute = null
                        result.success(route)
                    }
                    "show" -> {
                        val id = call.argument<Int>("id") ?: 1
                        val title = call.argument<String>("title") ?: "Amethyst Ecos"
                        val body = call.argument<String>("body") ?: ""
                        val route = call.argument<String>("route")
                        result.success(showNotification(id, title, body, route))
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    // ------------------------------------------------------------ share sheet

    /** Copies shared content URIs into app cache so later reads need no grant. */
    private fun collectSharedFiles(intent: Intent?): List<Map<String, Any?>> {
        if (!isShareIntent(intent)) return emptyList()
        val action = intent!!.action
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
                val folder = File(inbox, "${System.currentTimeMillis()}_${index}")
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

    // -------------------------------------------------------------- downloads

    private fun saveToDownloads(
        sourcePath: String,
        displayName: String,
        mimeType: String?,
    ): String {
        val source = File(sourcePath)
        if (!source.exists()) {
            throw IllegalArgumentException("The file no longer exists.")
        }
        val safeName = safeDisplayName(displayName)
        val mime = mimeType?.takeIf { it.isNotBlank() }
            ?: "application/octet-stream"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                values,
            ) ?: throw IllegalStateException("Could not create the download entry.")
            try {
                val output = resolver.openOutputStream(uri)
                    ?: throw IllegalStateException("Could not open the download entry.")
                output.use { target ->
                    source.inputStream().use { input -> input.copyTo(target) }
                }
                val done = ContentValues().apply {
                    put(MediaStore.Downloads.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
                return uri.toString()
            } catch (error: Exception) {
                runCatching { resolver.delete(uri, null, null) }
                throw error
            }
        }
        @Suppress("DEPRECATION")
        val dir = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS,
        )
        if (!dir.exists() && !dir.mkdirs()) {
            throw IllegalStateException("The Downloads folder is not available.")
        }
        var target = uniqueFile(dir, safeName)
        val temp = File(dir, ".amethyst-${System.currentTimeMillis()}.part")
        source.inputStream().use { input ->
            FileOutputStream(temp).use { output -> input.copyTo(output) }
        }
        if (target.exists()) target = uniqueFile(dir, safeName)
        if (!temp.renameTo(target)) {
            temp.delete()
            throw IllegalStateException("Could not finish saving the download.")
        }
        return target.absolutePath
    }

    private fun uniqueFile(dir: File, name: String): File {
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var candidate = File(dir, name)
        var counter = 1
        while (candidate.exists()) {
            candidate = File(dir, "$base ($counter)$ext")
            counter++
        }
        return candidate
    }

    // ------------------------------------------------------------ open files

    private fun openFile(path: String, mimeType: String?): String? {
        if (path.isEmpty()) return "The file location is not known."
        val uri: Uri
        try {
            uri = if (path.startsWith("content://")) {
                Uri.parse(path)
            } else {
                val file = File(path)
                if (!file.exists()) {
                    return "The downloaded file is no longer in Downloads."
                }
                FileProvider.getUriForFile(
                    this,
                    "$packageName.fileprovider",
                    file,
                )
            }
        } catch (error: Exception) {
            return error.message ?: "Could not access the file."
        }
        val type = mimeType?.takeIf { it.isNotBlank() }
            ?: contentResolver.getType(uri)
            ?: "*/*"
        val view = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, type)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            startActivity(view)
            null
        } catch (_: ActivityNotFoundException) {
            "No application can open this file."
        } catch (error: Exception) {
            error.message ?: "Could not open the file."
        }
    }

    // ---------------------------------------------------------- notifications

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                NOTIFICATION_CHANNEL_ID,
                "Amethyst Ecos",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Ecosystem, message and file events"
                enableLights(true)
                lightColor = 0xFF9B6BFF.toInt()
                enableVibration(true)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun notificationAllowed(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        if (notificationAllowed()) {
            result.success(true)
            return
        }
        pendingNotificationResult?.success(false)
        pendingNotificationResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST_CODE,
        )
    }

    @Suppress("DEPRECATION")
    private fun showNotification(
        id: Int,
        title: String,
        body: String,
        route: String?,
    ): Boolean {
        if (!notificationAllowed()) return false
        try {
            ensureNotificationChannel()
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                if (route != null) putExtra(EXTRA_ROUTE, route)
            }
            var pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                pendingFlags = pendingFlags or PendingIntent.FLAG_IMMUTABLE
            }
            val contentIntent = PendingIntent.getActivity(
                this,
                id,
                intent,
                pendingFlags,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
            } else {
                Notification.Builder(this)
            }
            val notification = builder
                .setSmallIcon(applicationInfo.icon)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(contentIntent)
                .build()
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(id, notification)
            return true
        } catch (error: Exception) {
            Log.w(TAG, "Could not show a notification: ${error.message}")
            return false
        }
    }

    // ---------------------------------------------------------------- Wi-Fi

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
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            val pending = pendingNotificationResult
            pendingNotificationResult = null
            pending?.success(notificationAllowed())
            return
        }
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
        val notificationPending = pendingNotificationResult
        pendingNotificationResult = null
        notificationPending?.success(false)
        super.onDestroy()
    }

    companion object {
        private const val PERMISSION_REQUEST_CODE = 45231
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 45232
        private const val NOTIFICATION_CHANNEL_ID = "amethystecos_events"
        private const val EXTRA_ROUTE = "amethyst_route"
        private const val TAG = "Amethyst"
    }
}
