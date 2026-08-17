package ai.mehfil.mehfil_app

import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// AudioServiceActivity (not the default FlutterActivity) so hardware media
// buttons and the lock-screen controls are routed into the audio service.
class MainActivity : AudioServiceActivity() {
    private val channel = "ai.mehfil/security"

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
