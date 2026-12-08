package com.example.driver_monitoring

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * On-device Qwen2.5-1.5B-Instruct (llama.cpp) for driving recommendations.
 *
 * The model ships inside the APK (assets/llm) and is copied once to the
 * app's private storage, since llama.cpp loads from a file path. Builds
 * without the bundled file fall back to the one-time download (Dart side). All native calls run on one worker thread; prompts contain
 * session totals only.
 */
class LlmChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "roadaware/llm")
    private val worker: ExecutorService = Executors.newSingleThreadExecutor()
    private var loaded = false

    private val modelFile: File
        get() = File(File(context.filesDir, "llm"), MODEL_FILE_NAME)

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "info" -> result.success(info())
            "install" -> worker.execute { installBundled(result) }
            "verify" -> worker.execute { verify(call, result) }
            "load" -> worker.execute { load(result) }
            "generate" -> worker.execute { generate(call, result) }
            "delete" -> worker.execute {
                if (libraryLoaded) nativeRelease()
                loaded = false
                result.success(modelFile.delete() || !modelFile.exists())
            }
            else -> result.notImplemented()
        }
    }

    private fun info(): Map<String, Any?> {
        modelFile.parentFile?.mkdirs()
        // Free space taken by a previously bundled model (e.g. the old SmolLM2 file).
        modelFile.parentFile?.listFiles()
            ?.filter {
                (it.name.endsWith(".gguf") || it.name.endsWith(".gguf.part")) &&
                    !it.name.startsWith(MODEL_FILE_NAME)
            }
            ?.forEach { it.delete() }
        return mapOf(
            "available" to (libraryLoaded && nativeIsAvailable()),
            "path" to modelFile.absolutePath,
            "exists" to modelFile.exists(),
            "bytes" to if (modelFile.exists()) modelFile.length() else 0L,
            "bundled" to bundled,
            "loaded" to loaded,
        )
    }

    /** The model file is packaged in this APK. */
    private val bundled: Boolean
        get() = try {
            context.assets.list(ASSET_DIR)?.contains(MODEL_FILE_NAME) == true
        } catch (_: Exception) {
            false
        }

    /** Copies the packaged model to private storage (once, about 940 MB). */
    private fun installBundled(result: MethodChannel.Result) {
        val part = File(modelFile.path + ".part")
        try {
            modelFile.parentFile?.mkdirs()
            context.assets.open("$ASSET_DIR/$MODEL_FILE_NAME").use { input ->
                part.outputStream().use { output -> input.copyTo(output, 1 shl 20) }
            }
            if (modelFile.exists()) modelFile.delete()
            if (!part.renameTo(modelFile)) throw IllegalStateException("rename failed")
            result.success(true)
        } catch (error: Exception) {
            part.delete()
            result.error(
                "install_failed",
                "The built-in AI model could not be installed. Free some storage and reopen Settings.",
                null,
            )
        }
    }

    /** SHA-256 of a downloaded file, compared with the published hash. */
    private fun verify(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        val expected = call.argument<String>("sha256")?.lowercase()
        if (path == null || expected == null) {
            result.error("invalid_args", "Path and hash are required.", null)
            return
        }
        try {
            val digest = MessageDigest.getInstance("SHA-256")
            File(path).inputStream().buffered(1 shl 20).use { input ->
                val buffer = ByteArray(1 shl 20)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    digest.update(buffer, 0, read)
                }
            }
            val actual = digest.digest().joinToString("") { "%02x".format(it) }
            result.success(actual == expected)
        } catch (error: Exception) {
            result.error("verify_failed", "The model file could not be checked.", null)
        }
    }

    private fun load(result: MethodChannel.Result) {
        if (!libraryLoaded || !nativeIsAvailable()) {
            result.error("unavailable", "On-device AI is not supported on this device.", null)
            return
        }
        if (!modelFile.exists()) {
            result.error("no_model", "Download the on-device AI model first.", null)
            return
        }
        if (!loaded) {
            val threads = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)
            loaded = nativeLoad(modelFile.absolutePath, threads)
        }
        if (loaded) result.success(true)
        else result.error("load_failed", "The on-device AI model could not be loaded.", null)
    }

    private fun generate(call: MethodCall, result: MethodChannel.Result) {
        val system = call.argument<String>("system")
        val user = call.argument<String>("user")
        val grammar = call.argument<String>("grammar")
        val maxTokens = call.argument<Int>("maxTokens") ?: 300
        if (!loaded) {
            result.error("not_loaded", "The on-device AI model is not loaded.", null)
            return
        }
        if (system == null || user == null || grammar == null) {
            result.error("invalid_args", "Prompt is incomplete.", null)
            return
        }
        val text = nativeGenerate(system, user, grammar, maxTokens)
        if (text == null) result.error("generate_failed", "The on-device AI could not answer.", null)
        else result.success(text)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        worker.execute { if (libraryLoaded) nativeRelease() }
        worker.shutdown()
    }

    private external fun nativeIsAvailable(): Boolean
    private external fun nativeLoad(path: String, threads: Int): Boolean
    private external fun nativeGenerate(system: String, user: String, grammar: String, maxTokens: Int): String?
    private external fun nativeRelease()

    companion object {
        const val MODEL_FILE_NAME = "Qwen2.5-1.5B-Instruct-Q4_0.gguf"
        private const val ASSET_DIR = "llm"

        private val libraryLoaded: Boolean = try {
            System.loadLibrary("roadaware_llm")
            true
        } catch (_: UnsatisfiedLinkError) {
            false
        }
    }
}
