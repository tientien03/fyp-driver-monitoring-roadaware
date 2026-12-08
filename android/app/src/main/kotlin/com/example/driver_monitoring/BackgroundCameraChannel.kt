package com.example.driver_monitoring

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import android.util.Size
import android.view.Surface
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Front camera for monitoring while the app is in the background (another
 * app such as Google Maps in front, or the screen off).
 *
 * The Flutter camera plugin is tied to the Activity and closes when it stops,
 * so this camera is bound to its own lifecycle instead. Android only allows
 * it because the monitoring foreground service (type "camera") was started
 * while the app was visible. Frames go to Dart as NV21 for the same ML Kit +
 * YOLO pipeline used in the app; nothing is stored. A partial wake lock
 * keeps the CPU running with the screen off.
 */
class BackgroundCameraChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, LifecycleOwner {
    private val methods = MethodChannel(messenger, "roadaware/background_camera")
    private val frames = EventChannel(messenger, "roadaware/background_camera/frames")
    private val main = Handler(Looper.getMainLooper())
    private val analysisExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val registry = LifecycleRegistry(this)
    private var sink: EventChannel.EventSink? = null
    private var provider: ProcessCameraProvider? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var lastFrameAt = 0L
    private var running = false

    override val lifecycle: Lifecycle get() = registry

    init {
        methods.setMethodCallHandler(this)
        frames.setStreamHandler(this)
        registry.currentState = Lifecycle.State.CREATED
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(result, attempt = 0)
            "stop" -> {
                stop()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    /**
     * Binds the front camera. The in-app camera may still be closing, so a
     * failed bind is retried for up to about 5 s.
     */
    private fun start(result: MethodChannel.Result, attempt: Int) {
        if (running) return result.success(true)
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            try {
                val cameraProvider = future.get()
                provider = cameraProvider
                val analysis = ImageAnalysis.Builder()
                    .setResolutionSelector(
                        ResolutionSelector.Builder().setResolutionStrategy(
                            ResolutionStrategy(
                                Size(640, 480),
                                ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER,
                            ),
                        ).build(),
                    )
                    // Portrait, matching the in-app frames (rotation = sensor).
                    .setTargetRotation(Surface.ROTATION_0)
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_YUV_420_888)
                    .build()
                analysis.setAnalyzer(analysisExecutor, ::onFrame)
                cameraProvider.unbindAll()
                registry.currentState = Lifecycle.State.RESUMED
                cameraProvider.bindToLifecycle(this, CameraSelector.DEFAULT_FRONT_CAMERA, analysis)
                running = true
                acquireWakeLock()
                result.success(true)
            } catch (error: Exception) {
                registry.currentState = Lifecycle.State.CREATED
                if (attempt < 16) {
                    main.postDelayed({ start(result, attempt + 1) }, 300)
                } else {
                    Log.e(TAG, "Background camera could not start", error)
                    result.error("camera_unavailable", "The camera could not start in the background.", error.message)
                }
            }
        }, ContextCompat.getMainExecutor(context))
    }

    private fun onFrame(image: ImageProxy) {
        image.use {
            // About 10 frames per second is enough: face analysis samples every
            // 200 ms and the behaviour model once per second.
            val now = System.currentTimeMillis()
            if (now - lastFrameAt < 100 || sink == null) return
            lastFrameAt = now
            val width = it.width and 1.inv()
            val height = it.height and 1.inv()
            val nv21 = toNv21(it, width, height)
            val frame = mapOf(
                "bytes" to nv21,
                "width" to width,
                "height" to height,
                "rotation" to it.imageInfo.rotationDegrees,
            )
            main.post { sink?.success(frame) }
        }
    }

    /** YUV_420_888 (any row/pixel stride) to packed NV21 (Y plane, then VU). */
    private fun toNv21(image: ImageProxy, width: Int, height: Int): ByteArray {
        val out = ByteArray(width * height * 3 / 2)
        val y = image.planes[0]
        val yBuffer = y.buffer
        var index = 0
        for (row in 0 until height) {
            val rowStart = row * y.rowStride
            for (col in 0 until width) {
                out[index++] = yBuffer.get(rowStart + col * y.pixelStride)
            }
        }
        val u = image.planes[1]
        val v = image.planes[2]
        val uBuffer = u.buffer
        val vBuffer = v.buffer
        for (row in 0 until height / 2) {
            for (col in 0 until width / 2) {
                out[index++] = vBuffer.get(row * v.rowStride + col * v.pixelStride)
                out[index++] = uBuffer.get(row * u.rowStride + col * u.pixelStride)
            }
        }
        return out
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        // Released in stop(); the timeout is a safety net only.
        wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "roadaware:background_monitoring")
            .apply { acquire(12 * 60 * 60 * 1000L) }
    }

    private fun stop() {
        running = false
        provider?.unbindAll()
        registry.currentState = Lifecycle.State.CREATED
        wakeLock?.takeIf { it.isHeld }?.release()
        wakeLock = null
    }

    fun dispose() {
        stop()
        methods.setMethodCallHandler(null)
        frames.setStreamHandler(null)
        analysisExecutor.shutdown()
    }

    companion object {
        private const val TAG = "BackgroundCamera"
    }
}
