package com.daccord_projects.daccord

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Hosts the `com.daccord.app/installer` method channel used by the in-app
/// self-updater (see `lib/features/updates/services/update_installer.dart`).
/// `installApk` opens a downloaded APK with the system package installer via a
/// FileProvider content URI, routing the user to grant "install unknown apps"
/// first when needed.
///
/// Also hosts `com.daccord.app/background_connection`, which starts/stops the
/// [BackgroundConnectionService] foreground service (see
/// `lib/features/notifications/controllers/background_connection.dart`),
/// `com.daccord.app/mobile_call`, which manages [VoiceCallService] (ongoing
/// call notification + Bluetooth headset controls) and [ScreenCaptureService]
/// (Android 14+ `mediaProjection` foreground service), and
/// `com.daccord.app/device_id`, whose `androidId` returns
/// `Settings.Secure.ANDROID_ID` — the raw input to the per-server device
/// fingerprint (see `lib/features/authentication/services/device_fingerprint.dart`).
/// The raw value is hashed on the Dart side and never sent anywhere.
class MainActivity : FlutterActivity() {
    private val channelName = "com.daccord.app/installer"
    private val backgroundChannelName = "com.daccord.app/background_connection"
    private val mobileCallChannelName = "com.daccord.app/mobile_call"
    private val deviceIdChannelName = "com.daccord.app/device_id"
    private var mobileCallChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("no_path", "Missing APK path.", null)
                        } else {
                            try {
                                installApk(path)
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("install_failed", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backgroundChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        try {
                            BackgroundConnectionService.start(this)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("start_failed", e.message, null)
                        }
                    }
                    "stop" -> {
                        BackgroundConnectionService.stop(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        val callChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            mobileCallChannelName,
        )
        mobileCallChannel = callChannel
        VoiceCallService.actionListener = { action ->
            runOnUiThread {
                mobileCallChannel?.invokeMethod(action, null)
            }
        }
        callChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startCall" -> {
                    val channelLabel = call.argument<String>("channelName") ?: "Voice call"
                    val muted = call.argument<Boolean>("muted") ?: false
                    VoiceCallService.start(this, channelLabel, muted)
                    result.success(null)
                }
                "updateCall" -> {
                    val channelLabel = call.argument<String>("channelName") ?: "Voice call"
                    val muted = call.argument<Boolean>("muted") ?: false
                    VoiceCallService.update(this, channelLabel, muted)
                    result.success(null)
                }
                "stopCall" -> {
                    VoiceCallService.stop(this)
                    result.success(null)
                }
                "startScreenCapture" -> {
                    ScreenCaptureService.start(this) { ready ->
                        result.success(ready)
                    }
                }
                "stopScreenCapture" -> {
                    ScreenCaptureService.stop(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceIdChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "androidId" -> {
                        try {
                            result.success(
                                Settings.Secure.getString(
                                    contentResolver,
                                    Settings.Secure.ANDROID_ID,
                                ),
                            )
                        } catch (e: Exception) {
                            result.error("device_id_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        VoiceCallService.actionListener = null
        mobileCallChannel?.setMethodCallHandler(null)
        mobileCallChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun installApk(path: String) {
        // Android O+ gates sideloading behind a per-app "install unknown apps"
        // permission. Send the user to grant it rather than failing silently.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            throw IllegalStateException(
                "Allow installing apps from Daccord, then tap Update again.",
            )
        }

        val file = File(path)
        val uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
