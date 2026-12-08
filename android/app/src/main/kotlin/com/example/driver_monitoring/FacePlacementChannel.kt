package com.example.driver_monitoring

import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.Face
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetector
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.facemesh.FaceMesh
import com.google.mlkit.vision.facemesh.FaceMeshDetection
import com.google.mlkit.vision.facemesh.FaceMeshDetector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.hypot

/** Local, transient face mesh and head-pose analysis. */
class FacePlacementChannel(messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "roadaware/face_placement")

    private data class AnalyzerSession(
        val mesh: FaceMeshDetector,
        val pose: FaceDetector
    )
    private val detectors = mutableMapOf<Int, AnalyzerSession>()
    private var nextSession = 1

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "create" -> {
                try {
                    val session = nextSession++
                    val mesh = FaceMeshDetection.getClient()
                    try {
                        val poseOptions = FaceDetectorOptions.Builder()
                            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
                            // Short-lived ids keep the same driver across frames;
                            // they are never stored (docs/09).
                            .enableTracking()
                            .build()
                        detectors[session] = AnalyzerSession(
                            mesh,
                            FaceDetection.getClient(poseOptions)
                        )
                    } catch (error: Exception) {
                        mesh.close()
                        throw error
                    }
                    result.success(session)
                } catch (error: Exception) {
                    Log.e(TAG, "Could not create ML Kit face analyzers", error)
                    result.error("analysis_unavailable", "Face analysis is unavailable.", null)
                }
            }
            "detect" -> detect(call, result)
            "close" -> {
                call.argument<Int>("session")?.let {
                    detectors.remove(it)?.also { session ->
                        session.mesh.close()
                        session.pose.close()
                    }
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun detect(call: MethodCall, result: MethodChannel.Result) {
        val session = call.argument<Int>("session")?.let { detectors[it] }
        val bytes = call.argument<ByteArray>("bytes")
        val width = call.argument<Int>("width") ?: 0
        val height = call.argument<Int>("height") ?: 0
        val rotation = call.argument<Int>("rotation") ?: -1
        if (session == null || bytes == null || width <= 0 || height <= 0 ||
            width % 2 != 0 || height % 2 != 0 || rotation !in listOf(0, 90, 180, 270) ||
            bytes.size.toLong() != width.toLong() * height.toLong() * 3 / 2) {
            result.error("invalid_frame", "Face analysis input is unavailable.", null)
            return
        }
        val uprightWidth = if (rotation == 90 || rotation == 270) height else width
        val uprightHeight = if (rotation == 90 || rotation == 270) width else height
        val brightness = averageLuma(bytes, width * height)
        try {
            val image = InputImage.fromByteArray(
                bytes, width, height, rotation, InputImage.IMAGE_FORMAT_NV21
            )
            session.mesh.process(image)
                .addOnSuccessListener { meshes ->
                    session.pose.process(image)
                        .addOnSuccessListener { faces ->
                            result.success(faceResults(meshes, faces, uprightWidth, uprightHeight, brightness))
                        }
                .addOnFailureListener { error ->
                    Log.e(TAG, "ML Kit head pose analysis failed", error)
                    result.error("analysis_failed", "Head pose analysis could not run.", error.message)
                        }
                }
                .addOnFailureListener { error ->
                    Log.e(TAG, "ML Kit face mesh analysis failed", error)
                    result.error("analysis_failed", "Face analysis could not run.", error.message)
                }
        } catch (error: Exception) {
            Log.e(TAG, "Could not submit image to ML Kit", error)
            result.error("analysis_failed", "Face analysis could not run.", error.message)
        }
    }

    private fun faceResults(
        meshes: List<FaceMesh>,
        faces: List<Face>,
        uprightWidth: Int,
        uprightHeight: Int,
        brightness: Double
    ): List<Map<String, Any?>> {
        // Every face the pose detector finds is returned (passengers far
        // away may have no mesh); each mesh is paired with the nearest face.
        val unmatchedMeshes = meshes.toMutableList()
        val pairs = faces.map { face ->
            val bounds = face.boundingBox
            val mesh = unmatchedMeshes.minByOrNull { candidate ->
                centreDistance(candidate.boundingBox, bounds)
            }?.takeIf {
                centreDistance(it.boundingBox, bounds) <=
                    0.25 * bounds.width().toDouble() * bounds.width().toDouble()
            }?.also(unmatchedMeshes::remove)
            mesh to face
        } + unmatchedMeshes.map { it to null }
        return pairs.map { (mesh, face) ->
            if (mesh == null) {
                poseOnly(face!!, uprightWidth, uprightHeight, brightness)
            } else {
                meshResult(mesh, face, uprightWidth, uprightHeight, brightness)
            }
        }
    }

    private fun centreDistance(a: android.graphics.Rect, b: android.graphics.Rect): Double {
        val dx = ((a.left + a.right) - (b.left + b.right)) / 2.0
        val dy = ((a.top + a.bottom) - (b.top + b.bottom)) / 2.0
        return dx * dx + dy * dy
    }

    private fun poseOnly(
        face: Face,
        uprightWidth: Int,
        uprightHeight: Int,
        brightness: Double
    ): Map<String, Any?> {
        val bounds = face.boundingBox
        return mapOf(
            "left" to bounds.left.toDouble() / uprightWidth,
            "top" to bounds.top.toDouble() / uprightHeight,
            "right" to bounds.right.toDouble() / uprightWidth,
            "bottom" to bounds.bottom.toDouble() / uprightHeight,
            "landmarks" to emptyMap<String, Any>(),
            "faceCenterX" to bounds.exactCenterX().toDouble() / uprightWidth,
            "faceCenterY" to bounds.exactCenterY().toDouble() / uprightHeight,
            "faceScale" to bounds.width().toDouble() / uprightWidth,
            "imageBrightness" to brightness,
            "headPitchDegrees" to face.headEulerAngleX.takeIf { it.isFinite() },
            "headYawDegrees" to face.headEulerAngleY.takeIf { it.isFinite() },
            "headRollDegrees" to face.headEulerAngleZ.takeIf { it.isFinite() },
            "trackingId" to face.trackingId
        )
    }

    private fun meshResult(
        mesh: FaceMesh,
        face: Face?,
        uprightWidth: Int,
        uprightHeight: Int,
        brightness: Double
    ): Map<String, Any?> {
        val points = mesh.allPoints.associateBy { it.index }
        fun point(index: Int) = points[index]?.position
        fun distance(first: Int, second: Int): Double? {
            val a = point(first) ?: return null
            val b = point(second) ?: return null
            return hypot((a.x - b.x).toDouble(), (a.y - b.y).toDouble())
        }
        // EAR = (|p2-p6| + |p3-p5|) / (2|p1-p4|). Each upper-lid point is paired
        // with the lower-lid point directly below it (left 385-380, 387-373;
        // right 160-144, 158-153). Diagonal pairs never reach zero when the eye
        // closes, so closed eyes would stay above the cutoff.
        fun eyeRatio(cornerA: Int, upperA: Int, upperB: Int,
                     cornerB: Int, lowerA: Int, lowerB: Int): Double? {
            val firstOpening = distance(upperA, lowerA) ?: return null
            val secondOpening = distance(upperB, lowerB) ?: return null
            val eyeWidth = distance(cornerA, cornerB) ?: return null
            if (eyeWidth <= 0.0) return null
            return (firstOpening + secondOpening) / (2.0 * eyeWidth)
        }
        val leftEar = eyeRatio(362, 385, 387, 263, 380, 373)
        val rightEar = eyeRatio(33, 160, 158, 133, 144, 153)
        val eyeRatios = listOfNotNull(leftEar, rightEar)
        val mouthGap = distance(13, 14)
        val mouthWidth = distance(78, 308)
        val bounds = mesh.boundingBox

        fun normalizedPoint(index: Int): Map<String, Double>? {
            val position = point(index) ?: return null
            return mapOf(
                "x" to position.x.toDouble() / uprightWidth,
                "y" to position.y.toDouble() / uprightHeight
            )
        }

        val leftEyePoints = listOf(362, 385, 387, 380, 373, 263)
            .mapNotNull(::point)
        val rightEyePoints = listOf(33, 160, 158, 144, 153, 133)
            .mapNotNull(::point)
        fun center(points: List<com.google.mlkit.vision.common.PointF3D>): Map<String, Double>? {
            if (points.isEmpty()) return null
            return mapOf(
                "x" to points.map { it.x.toDouble() }.average() / uprightWidth,
                "y" to points.map { it.y.toDouble() }.average() / uprightHeight
            )
        }
        val landmarks = mutableMapOf<String, Map<String, Double>>()
        center(leftEyePoints)?.let { landmarks["leftEye"] = it }
        center(rightEyePoints)?.let { landmarks["rightEye"] = it }
        normalizedPoint(1)?.let { landmarks["noseBase"] = it }
        normalizedPoint(61)?.let { landmarks["mouthLeft"] = it }
        normalizedPoint(291)?.let { landmarks["mouthRight"] = it }
        normalizedPoint(14)?.let { landmarks["mouthBottom"] = it }

        return mapOf(
            "left" to bounds.left.toDouble() / uprightWidth,
            "top" to bounds.top.toDouble() / uprightHeight,
            "right" to bounds.right.toDouble() / uprightWidth,
            "bottom" to bounds.bottom.toDouble() / uprightHeight,
            "landmarks" to landmarks,
            "eyeOpenRatio" to eyeRatios.takeIf { it.isNotEmpty() }?.average(),
            "leftEyeOpenRatio" to leftEar,
            "rightEyeOpenRatio" to rightEar,
            "faceCenterX" to bounds.exactCenterX().toDouble() / uprightWidth,
            "faceCenterY" to bounds.exactCenterY().toDouble() / uprightHeight,
            "faceScale" to bounds.width().toDouble() / uprightWidth,
            "imageBrightness" to brightness,
            "mouthOpenRatio" to if (mouthWidth != null && mouthWidth > 0.0 && mouthGap != null) {
                mouthGap / mouthWidth
            } else {
                null
            },
            "headPitchDegrees" to face?.headEulerAngleX?.takeIf { it.isFinite() },
            "headYawDegrees" to face?.headEulerAngleY?.takeIf { it.isFinite() },
            "headRollDegrees" to face?.headEulerAngleZ?.takeIf { it.isFinite() },
            "trackingId" to face?.trackingId
        )
    }

    private fun averageLuma(bytes: ByteArray, yPlaneSize: Int): Double {
        val step = 16
        var total = 0L
        var count = 0
        var index = 0
        while (index < yPlaneSize) {
            total += bytes[index].toInt() and 0xff
            count++
            index += step
        }
        return if (count == 0) 0.0 else total.toDouble() / count
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        detectors.values.forEach {
            it.mesh.close()
            it.pose.close()
        }
        detectors.clear()
    }

    private companion object {
        const val TAG = "FacePlacementChannel"
    }
}
