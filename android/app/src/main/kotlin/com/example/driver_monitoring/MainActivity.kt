package com.example.driver_monitoring

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.os.Build
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class MainActivity : FlutterActivity() {
    private var facePlacement: FacePlacementChannel? = null
    private var cameraModelFrame: CameraModelFrameChannel? = null
    private var alerts: AlertChannel? = null
    private var llm: LlmChannel? = null
    private var backgroundCamera: BackgroundCameraChannel? = null
    private var bubble: MonitoringBubbleChannel? = null
    private var warningNotification: WarningNotificationChannel? = null

    /** CSV files waiting for the driver to pick a save location. */
    private var pendingExport: Pair<Map<String, String>, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        facePlacement = FacePlacementChannel(flutterEngine.dartExecutor.binaryMessenger)
        cameraModelFrame = CameraModelFrameChannel(flutterEngine.dartExecutor.binaryMessenger)
        alerts = AlertChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        llm = LlmChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        backgroundCamera = BackgroundCameraChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        bubble = MonitoringBubbleChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        warningNotification = WarningNotificationChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // Demo mode (synthetic sessions, illustrated driver) is emulator-only.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "roadaware/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "isEmulator") result.success(isEmulator()) else result.notImplemented()
            }
        // Settings → Export my data: Android "Save as" screen, then one .zip
        // of CSV files. No storage permission (docs/09).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "roadaware/export")
            .setMethodCallHandler { call, result ->
                if (call.method != "saveZip") return@setMethodCallHandler result.notImplemented()
                if (pendingExport != null) {
                    return@setMethodCallHandler result.error("busy", "An export is already open.", null)
                }
                pendingExport = (call.argument<Map<String, String>>("files") ?: emptyMap()) to result
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType("application/zip")
                    .putExtra(Intent.EXTRA_TITLE, call.argument<String>("fileName") ?: "roadaware_export.zip")
                @Suppress("DEPRECATION")
                startActivityForResult(intent, EXPORT_REQUEST)
            }
    }

    @Deprecated("Needed for the Save-as screen result.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != EXPORT_REQUEST) return
        val (files, result) = pendingExport ?: return
        pendingExport = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(false) // driver cancelled
            return
        }
        Thread {
            try {
                val stream = contentResolver.openOutputStream(uri)
                    ?: throw IllegalStateException("Could not open the chosen file.")
                ZipOutputStream(stream).use { zip ->
                    for ((name, text) in files) {
                        zip.putNextEntry(ZipEntry(name))
                        zip.write(text.toByteArray(Charsets.UTF_8))
                        zip.closeEntry()
                    }
                }
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("write_failed", e.message, null) }
            }
        }.start()
    }

    private fun isEmulator(): Boolean =
        Build.FINGERPRINT.startsWith("generic") ||
            Build.FINGERPRINT.contains("emulator") ||
            Build.HARDWARE.contains("goldfish") ||
            Build.HARDWARE.contains("ranchu") ||
            Build.PRODUCT.contains("sdk") ||
            Build.MODEL.contains("Emulator") ||
            Build.MODEL.contains("Android SDK built for")

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        facePlacement?.dispose()
        facePlacement = null
        cameraModelFrame?.dispose()
        cameraModelFrame = null
        alerts?.dispose()
        alerts = null
        llm?.dispose()
        llm = null
        backgroundCamera?.dispose()
        backgroundCamera = null
        bubble?.dispose()
        bubble = null
        warningNotification?.dispose()
        warningNotification = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    companion object {
        private const val EXPORT_REQUEST = 4701
    }
}
