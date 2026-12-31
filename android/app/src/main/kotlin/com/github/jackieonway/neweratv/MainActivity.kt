package com.github.jackieonway.neweratv

import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.util.Rational
import android.content.Context
import android.content.pm.ActivityInfo
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private data class WindowState(
        val orientation: Int,
        val brightness: Float,
        val visibility: Int,
        val statusBarVisible: Boolean,
        val navigationBarVisible: Boolean,
        val keepScreenOn: Boolean,
        val behavior: Int?,
    )

    private var previous: WindowState? = null
    private var beforeLiveRotation: Int? = null

    private var pipChannel: MethodChannel? = null

    private fun enterWindow(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            !packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) ||
            isFinishing || isDestroyed) return false
        return try {
            enterPictureInPictureMode(PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9)).build())
        } catch (_: RuntimeException) {
            false
        }
    }

    override fun onPictureInPictureModeChanged(active: Boolean, config: Configuration) {
        super.onPictureInPictureModeChanged(active, config)
        pipChannel?.invokeMethod("changed", active)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        followLiveRotation(false)
        pipChannel?.setMethodCallHandler(null)
        pipChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun isTelevision(): Boolean {
        val config = resources.configuration
        return intent?.hasCategory(android.content.Intent.CATEGORY_LEANBACK_LAUNCHER) == true ||
            (config.uiMode and Configuration.UI_MODE_TYPE_MASK) == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            (config.touchscreen == Configuration.TOUCHSCREEN_NOTOUCH &&
                config.navigation == Configuration.NAVIGATION_DPAD)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "neweratv/device")
            .setMethodCallHandler { call, result ->
                if (call.method != "television") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                result.success(mapOf(
                    "tv" to isTelevision(),
                    "x86" to (Build.SUPPORTED_ABIS.firstOrNull() in listOf("x86_64", "x86")),
                ))
            }
        pipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "neweratv/picture_in_picture")
        pipChannel?.setMethodCallHandler { call, result ->
            if (call.method == "enter") result.success(enterWindow()) else result.notImplemented()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "neweratv/immersive_playback")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "followLiveRotation" -> {
                        followLiveRotation(call.arguments == true)
                        result.success(null)
                    }
                    "enter" -> { enterPlayback(call.arguments == true); result.success(null) }
                    "leave" -> { leavePlayback(); result.success(null) }
                    "brightness", "setBrightness" -> {
                        if (previous == null) {
                            result.error("unavailable", "Playback window unavailable", null)
                        } else if (call.method == "brightness") {
                            result.success(playbackBrightness())
                        } else {
                            val level = call.arguments as? Double
                            if (level == null || !level.isFinite()) {
                                result.error("invalid_level", "Invalid brightness level", null)
                            } else {
                                setPlaybackBrightness(level)
                                result.success(playbackBrightness())
                            }
                        }
                    }
                    "volume", "setVolume" -> {
                        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val stream = AudioManager.STREAM_MUSIC
                        val max = audio.getStreamMaxVolume(stream)
                        if (previous == null || max <= 0 || audio.isVolumeFixed) {
                            result.error("unavailable", "Media volume unavailable", null)
                        } else if (call.method == "volume") {
                            result.success(audio.getStreamVolume(stream).toDouble() / max)
                        } else {
                            val level = call.arguments as? Double
                            if (level == null || !level.isFinite()) {
                                result.error("invalid_level", "Invalid volume level", null)
                            } else {
                                val target = (level.coerceIn(0.0, 1.0) * max).roundToInt()
                                if (target != audio.getStreamVolume(stream)) {
                                    audio.setStreamVolume(stream, target, 0)
                                }
                                result.success(audio.getStreamVolume(stream).toDouble() / max)
                            }
                        }
                    }
                    "adjust" -> {
                        val delta = call.argument<Double>("delta")
                        if (delta == null || !delta.isFinite()) {
                            result.error("invalid_delta", "Invalid level change", null)
                        } else {
                            adjust(call.argument<Boolean>("brightness") == true, delta.coerceIn(-1.0, 1.0))
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // 仅在直播期间让手机跟随传感器，不改系统的自动旋转开关或电视方向。
    private fun followLiveRotation(enabled: Boolean) {
        if (enabled == (beforeLiveRotation != null)) return
        val orientation = if (enabled) {
            if (isTelevision()) return
            beforeLiveRotation = previous?.orientation ?: requestedOrientation
            ActivityInfo.SCREEN_ORIENTATION_SENSOR
        } else {
            val original = beforeLiveRotation ?: return
            beforeLiveRotation = null
            original
        }
        val fullscreen = previous
        if (fullscreen == null) {
            requestedOrientation = orientation
        } else {
            previous = fullscreen.copy(orientation = orientation)
        }
    }

    @Suppress("DEPRECATION")
    private fun enterPlayback(followRotation: Boolean) {
        if (previous != null) return
        val decor = window.decorView
        val insets = if (Build.VERSION.SDK_INT >= 30) decor.rootWindowInsets else null
        previous = WindowState(
            requestedOrientation,
            window.attributes.screenBrightness,
            decor.systemUiVisibility,
            if (Build.VERSION.SDK_INT >= 30) insets?.isVisible(WindowInsets.Type.statusBars()) ?: true else true,
            if (Build.VERSION.SDK_INT >= 30) insets?.isVisible(WindowInsets.Type.navigationBars()) ?: true else true,
            (window.attributes.flags and WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) != 0,
            if (Build.VERSION.SDK_INT >= 30) window.insetsController?.systemBarsBehavior else null,
        )
        if (!followRotation) {
            requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                hide(WindowInsets.Type.systemBars())
            }
        } else {
            decor.systemUiVisibility = decor.systemUiVisibility or View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_FULLSCREEN
        }
    }

    @Suppress("DEPRECATION")
    private fun leavePlayback() {
        val state = previous ?: return
        previous = null
        requestedOrientation = state.orientation
        window.attributes = window.attributes.apply { screenBrightness = state.brightness }
        if (state.keepScreenOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                state.behavior?.let { systemBarsBehavior = it }
                if (state.statusBarVisible) show(WindowInsets.Type.statusBars()) else hide(WindowInsets.Type.statusBars())
                if (state.navigationBarVisible) show(WindowInsets.Type.navigationBars()) else hide(WindowInsets.Type.navigationBars())
            }
        } else {
            window.decorView.systemUiVisibility = state.visibility
        }
    }

    private fun playbackBrightness(): Double {
        val current = window.attributes.screenBrightness
        if (current >= 0) return current.toDouble()
        return (Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0)
            .coerceIn(0.0, 1.0)
    }

    private fun setPlaybackBrightness(level: Double) {
        window.attributes = window.attributes.apply {
            screenBrightness = level.coerceIn(0.05, 1.0).toFloat()
        }
    }

    private fun adjust(brightness: Boolean, delta: Double) {
        if (previous == null) return
        if (brightness) {
            setPlaybackBrightness(playbackBrightness() + delta)
        } else {
            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            val current = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
            val target = (current + delta * max).roundToInt().coerceIn(0, max)
            if (target != current) audio.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
        }
    }

    override fun onDestroy() {
        leavePlayback()
        super.onDestroy()
    }
}
