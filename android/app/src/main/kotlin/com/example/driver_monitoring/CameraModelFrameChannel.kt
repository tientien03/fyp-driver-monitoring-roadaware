package com.example.driver_monitoring

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.YuvImage
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/** Encodes transient camera frames for local model inference. No frame is retained. */
class CameraModelFrameChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "roadaware/model_frame")
    private val encoderExecutor = Executors.newSingleThreadExecutor()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "encodeNv21Jpeg") {
            result.notImplemented()
            return
        }
        val bytes = call.argument<ByteArray>("bytes")
        val width = call.argument<Int>("width") ?: 0
        val height = call.argument<Int>("height") ?: 0
        val rotation = call.argument<Int>("rotation") ?: -1
        // Optional driver crop (upright, 0–1). It keeps the frame's aspect
        // ratio, so the model's own resize and letterbox stay the same.
        val crop = listOf("cropLeft", "cropTop", "cropRight", "cropBottom")
            .map { call.argument<Double>(it) }
            .takeIf { values -> values.all { it != null } }
            ?.map { it!! }
            ?.takeIf { (l, t, r, b) -> l >= 0.0 && t >= 0.0 && r <= 1.0 && b <= 1.0 && r > l && b > t }
        if (bytes == null || width <= 0 || height <= 0 || width % 2 != 0 ||
            height % 2 != 0 || rotation !in listOf(0, 90, 180, 270) ||
            bytes.size.toLong() != width.toLong() * height.toLong() * 3 / 2) {
            result.error("invalid_frame", "Camera frame is unavailable.", null)
            return
        }

        encoderExecutor.execute {
            try {
                val output = ByteArrayOutputStream()
                val image = YuvImage(bytes, ImageFormat.NV21, width, height, null)
                if (!image.compressToJpeg(Rect(0, 0, width, height), 92, output)) {
                    result.error("encode_failed", "Camera frame could not be encoded.", null)
                    return@execute
                }
                val jpeg = output.toByteArray()
                if (rotation == 0 && crop == null) {
                    result.success(jpeg)
                    return@execute
                }

                val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)
                if (bitmap == null) {
                    result.error("decode_failed", "Camera frame could not be prepared.", null)
                    return@execute
                }
                val matrix = Matrix().apply { postRotate(rotation.toFloat()) }
                val rotated = if (rotation == 0) bitmap else
                    Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
                val cropped = if (crop == null) rotated else {
                    val (l, t, r, b) = crop
                    val x = (l * rotated.width).toInt().coerceIn(0, rotated.width - 1)
                    val y = (t * rotated.height).toInt().coerceIn(0, rotated.height - 1)
                    val w = ((r - l) * rotated.width).toInt().coerceIn(1, rotated.width - x)
                    val h = ((b - t) * rotated.height).toInt().coerceIn(1, rotated.height - y)
                    Bitmap.createBitmap(rotated, x, y, w, h)
                }
                val finalOutput = ByteArrayOutputStream()
                cropped.compress(Bitmap.CompressFormat.JPEG, 92, finalOutput)
                if (cropped !== rotated) cropped.recycle()
                if (rotated !== bitmap) rotated.recycle()
                bitmap.recycle()
                result.success(finalOutput.toByteArray())
            } catch (_: Exception) {
                result.error("encode_failed", "Camera frame could not be prepared.", null)
            }
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        encoderExecutor.shutdownNow()
    }
}
