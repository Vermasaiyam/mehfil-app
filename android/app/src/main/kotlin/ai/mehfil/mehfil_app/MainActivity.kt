package ai.mehfil.mehfil_app

import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.provider.Settings
import android.util.DisplayMetrics
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// AudioServiceActivity (not the default FlutterActivity) so hardware media
// buttons and the lock-screen controls are routed into the audio service.
class MainActivity : AudioServiceActivity() {
    private val channel = "ai.mehfil/security"

    companion object {
        // The OS "Font size" slider is capped in Dart (SettingsService, 1.3x via
        // MediaQuery.textScaler). "Display size" is a different setting — it
        // changes densityDpi, which Flutter sees as a larger devicePixelRatio and
        // bypasses the textScaler cap. Cap it here so the UI can't be zoomed past
        // 1.12x of the device's default density, keeping rows/buttons usable at
        // max OS font + display-size settings. Mirrors ecommerce_app.
        private const val MAX_DISPLAY_SCALE = 1.12f
    }

    // Cap the "Display size" accessibility setting before the activity (and the
    // Flutter engine) read the configuration. At or below the cap is passed
    // through untouched, so normal devices are unaffected.
    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(capDisplaySize(newBase))
    }

    private fun capDisplaySize(context: Context): Context {
        // DENSITY_DEVICE_STABLE (the device's default density, independent of the
        // user's Display-size slider) is API 24+. Older devices pass through.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return context
        return try {
            val stableDensity = DisplayMetrics.DENSITY_DEVICE_STABLE
            if (stableDensity <= 0) return context
            val maxDensity = (stableDensity * MAX_DISPLAY_SCALE).toInt()
            val config = Configuration(context.resources.configuration)
            if (config.densityDpi > maxDensity) {
                config.densityDpi = maxDensity
                context.createConfigurationContext(config)
            } else {
                context
            }
        } catch (e: Exception) {
            // Never block startup over a display-size tweak.
            context
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "check" -> result.success(
                        mapOf(
                            "developerMode" to isDeveloperModeOn(),
                            "rooted" to isRooted(),
                        )
                    )
                    // FLAG_SECURE while a password is on screen: blocks
                    // screenshots and screen recording, and hides the window
                    // from the recents thumbnail.
                    "secureOn" -> {
                        runOnUiThread {
                            window.setFlags(
                                WindowManager.LayoutParams.FLAG_SECURE,
                                WindowManager.LayoutParams.FLAG_SECURE,
                            )
                        }
                        result.success(true)
                    }
                    "secureOff" -> {
                        runOnUiThread { window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE) }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Developer Options toggle, read from the global settings — no permission
    // needed, and it is exactly what the OS shows in Settings.
    private fun isDeveloperModeOn(): Boolean = try {
        Settings.Global.getInt(
            contentResolver,
            Settings.Global.DEVELOPMENT_SETTINGS_ENABLED,
            0,
        ) != 0
    } catch (_: Exception) {
        false
    }

    // A lightweight root heuristic: the su binary in any of the usual places, or
    // a test-keys build tag. Not exhaustive (defeating a determined root hider
    // is out of scope for a music player), just enough to warn.
    private fun isRooted(): Boolean {
        val paths = listOf(
            "/system/bin/su", "/system/xbin/su", "/sbin/su",
            "/system/app/Superuser.apk", "/data/local/bin/su",
            "/data/local/xbin/su", "/su/bin/su",
        )
        if (paths.any { File(it).exists() }) return true
        return android.os.Build.TAGS?.contains("test-keys") == true
    }
}
