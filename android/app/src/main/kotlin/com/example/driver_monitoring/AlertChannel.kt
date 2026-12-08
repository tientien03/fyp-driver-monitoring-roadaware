package com.example.driver_monitoring

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import java.util.Locale
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Driver alert output: a warning tone on the alarm stream and a vibration
 * pattern, plus one calm spoken rest prompt (Android TextToSpeech, offline
 * voices only). Uses only platform APIs (no audio assets, no microphone).
 * Reports which channels actually played so the app never claims an
 * unavailable one.
 */
class AlertChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "roadaware/alerts")
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var tone: ToneGenerator? = null

    /** Ready once the engine has started and an offline English voice is set. */
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    init {
        channel.setMethodCallHandler(this)
        tts = TextToSpeech(context) { status ->
            ttsReady = status == TextToSpeech.SUCCESS && useOfflineEnglishVoice()
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> result.success(
                mapOf(
                    "soundAvailable" to soundAvailable(),
                    "vibrationAvailable" to (vibrator()?.hasVibrator() == true),
                ),
            )
            "alert" -> {
                val urgent = call.argument<Boolean>("urgent") ?: false
                val sound = call.argument<Boolean>("sound") ?: false
                val vibrate = call.argument<Boolean>("vibration") ?: false
                result.success(
                    mapOf(
                        "sound" to (sound && playTone(urgent)),
                        "vibration" to (vibrate && vibrate(urgent)),
                    ),
                )
            }
            "speak" -> result.success(speak(call.argument<String>("text") ?: ""))
            else -> result.notImplemented()
        }
    }

    private fun soundAvailable(): Boolean =
        audio.getStreamVolume(AudioManager.STREAM_ALARM) > 0

    private fun playTone(urgent: Boolean): Boolean {
        if (!soundAvailable()) return false
        return try {
            val generator = tone ?: ToneGenerator(AudioManager.STREAM_ALARM, 100).also { tone = it }
            generator.stopTone()
            // Fatigue: longer, insistent pattern. Distraction: short double beep.
            if (urgent) {
                generator.startTone(ToneGenerator.TONE_CDMA_EMERGENCY_RINGBACK, 1500)
            } else {
                generator.startTone(ToneGenerator.TONE_PROP_BEEP2, 600)
            }
        } catch (_: RuntimeException) {
            tone = null
            false
        }
    }

    private fun vibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

    private fun vibrate(urgent: Boolean): Boolean {
        val vibrator = vibrator() ?: return false
        if (!vibrator.hasVibrator()) return false
        val pattern =
            if (urgent) longArrayOf(0, 500, 150, 500, 150, 500) else longArrayOf(0, 250, 120, 250)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, -1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pattern, -1)
            }
            true
        } catch (_: RuntimeException) {
            false
        }
    }

    /** Picks an English voice that works without a network connection. */
    private fun useOfflineEnglishVoice(): Boolean {
        val engine = tts ?: return false
        if (engine.setLanguage(Locale.US) < TextToSpeech.LANG_AVAILABLE &&
            engine.setLanguage(Locale.ENGLISH) < TextToSpeech.LANG_AVAILABLE
        ) {
            return false
        }
        if (engine.voice?.isNetworkConnectionRequired == false) return true
        val offline = engine.voices?.firstOrNull {
            it.locale.language == "en" && !it.isNetworkConnectionRequired
        } ?: return false
        return engine.setVoice(offline) == TextToSpeech.SUCCESS
    }

    /** Spoken like navigation guidance (media volume); never on the alarm. */
    private fun speak(text: String): Boolean {
        val engine = tts ?: return false
        if (!ttsReady || text.isBlank()) return false
        if (audio.getStreamVolume(AudioManager.STREAM_MUSIC) == 0) return false
        engine.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        return engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "rest_prompt") ==
            TextToSpeech.SUCCESS
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        tts?.shutdown()
        tts = null
        ttsReady = false
        tone?.release()
        tone = null
    }
}
