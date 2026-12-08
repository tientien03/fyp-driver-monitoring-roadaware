package com.example.driver_monitoring

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/**
 * Small draggable "monitoring active" bubble drawn over other apps (e.g.
 * Google Maps) while a session runs in the background. Tap opens the app.
 * Needs "Display over other apps" (SYSTEM_ALERT_WINDOW), which the driver
 * turns on once in Android settings; without it only the notification shows.
 */
class MonitoringBubbleChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "roadaware/monitoring_bubble")
    private val main = Handler(Looper.getMainLooper())
    private val windows = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private var bubble: LinearLayout? = null
    private var title: TextView? = null
    private var detail: TextView? = null
    private var params: WindowManager.LayoutParams? = null
    private val resetColour = Runnable { setColour(NORMAL) }

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canShow" -> result.success(Settings.canDrawOverlays(context))
            "openSettings" -> {
                val intent = Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${context.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(intent)
                result.success(null)
            }
            "show" -> result.success(show())
            "update" -> {
                title?.text = call.argument<String>("title") ?: ""
                detail?.text = call.argument<String>("detail") ?: ""
                if (call.argument<Boolean>("alert") == true) flashAlert()
                result.success(null)
            }
            "hide" -> {
                hide()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun show(): Boolean {
        if (bubble != null) return true
        if (!Settings.canDrawOverlays(context)) return false
        val dp = { v: Float ->
            TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, context.resources.displayMetrics).toInt()
        }
        val layout = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14f), dp(8f), dp(14f), dp(8f))
            background = GradientDrawable().apply {
                cornerRadius = dp(22f).toFloat()
                setColor(NORMAL)
            }
            elevation = dp(6f).toFloat()
            contentDescription = "Driver monitoring active. Tap to open."
        }
        title = TextView(context).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            paint.isFakeBoldText = true
            text = "● Monitoring"
        }
        detail = TextView(context).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
        }
        layout.addView(title)
        layout.addView(detail)

        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE
        }
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = dp(12f)
            y = dp(120f)
        }
        // Drag to move; a tap (little movement) opens the app.
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        layout.setOnTouchListener { view, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX; downY = event.rawY
                    startX = lp.x; startY = lp.y
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    lp.x = startX + (event.rawX - downX).toInt()
                    lp.y = startY + (event.rawY - downY).toInt()
                    windows.updateViewLayout(view, lp)
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (abs(event.rawX - downX) < dp(8f) && abs(event.rawY - downY) < dp(8f)) {
                        view.performClick()
                        openApp()
                    }
                    true
                }
                else -> false
            }
        }
        windows.addView(layout, lp)
        bubble = layout
        params = lp
        return true
    }

    private fun openApp() {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            ?: return
        context.startActivity(intent)
    }

    private fun flashAlert() {
        setColour(ALERT)
        main.removeCallbacks(resetColour)
        main.postDelayed(resetColour, 3000)
    }

    private fun setColour(colour: Int) {
        (bubble?.background as? GradientDrawable)?.setColor(colour)
    }

    private fun hide() {
        main.removeCallbacks(resetColour)
        bubble?.let { runCatching { windows.removeView(it) } }
        bubble = null
        title = null
        detail = null
        params = null
    }

    fun dispose() {
        hide()
        channel.setMethodCallHandler(null)
    }

    companion object {
        private val NORMAL = Color.parseColor("#E61E2A24")
        private val ALERT = Color.parseColor("#F0C62828")
    }
}
