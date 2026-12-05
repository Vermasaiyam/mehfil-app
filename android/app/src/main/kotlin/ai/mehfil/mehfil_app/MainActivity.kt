package ai.mehfil.mehfil_app

import android.app.SearchManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.MediaStore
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
    private val voiceChannel = "ai.mehfil/voice"
    private val powerChannel = "ai.mehfil/power"
    private val deviceChannel = "ai.mehfil/device"
    private val widgetsChannel = "ai.mehfil/widgets"

    // Saving a finished download straight onto a plugged-in drive. Its own
    // file because a pendrive is not a folder — see UsbExport.
    private val usb by lazy { UsbExport(this) }

    // A phrase the OS launched us with, held until Dart asks for it. The engine
    // is not running yet when onCreate reads the intent, so it cannot be pushed.
    private var pendingVoiceQuery: String? = null
    private var voice: MethodChannel? = null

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

    /** Hand [url] to a browser by name, so our own app links cannot catch it. */
    private fun openInBrowser(url: String): Boolean {
        return try {
            // "http://" with no host matches browsers and nothing else — an app
            // that handles a specific site cannot claim it.
            val probe = Intent(Intent.ACTION_VIEW, Uri.parse("http://"))
                .addCategory(Intent.CATEGORY_BROWSABLE)
            val browsers = packageManager.queryIntentActivities(probe, 0)
                .map { it.activityInfo.packageName }
                .filter { it != packageName }
                .distinct()
            if (browsers.isEmpty()) return false
            // The default browser first when it is one of them, so this opens
            // the browser the person actually uses.
            val preferred = packageManager
                .resolveActivity(probe, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo?.packageName
            val target = if (preferred != null && browsers.contains(preferred)) {
                preferred
            } else {
                browsers.first()
            }
            startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse(url))
                    .addCategory(Intent.CATEGORY_BROWSABLE)
                    .setPackage(target)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (e: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun apkInfo(path: String): Map<String, Any>? {
        if (path.isEmpty()) return null
        return try {
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
            val apk = packageManager.getPackageArchiveInfo(path, flags) ?: return null
            val mine = packageManager.getPackageInfo(packageName, flags)
            fun signers(p: android.content.pm.PackageInfo): Set<String> =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                    (p.signingInfo?.apkContentsSigners ?: emptyArray()).map { it.toCharsString() }.toSet()
                else (p.signatures ?: emptyArray()).map { it.toCharsString() }.toSet()
            val a = signers(apk)
            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) apk.longVersionCode
                       else apk.versionCode.toLong()
            mapOf(
                "pkg" to apk.packageName,
                "mine" to packageName,
                "code" to code,
                // An archive that reports no signer cannot be compared: treat as same.
                "sameSigner" to (a.isEmpty() || a == signers(mine)),
            )
        } catch (e: Exception) {
            null
        }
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

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingVoiceQuery = voiceQuery(intent)
    }

    // The folder picker SAF opens for a drive comes back here. Anything else
    // is somebody else's (the plugins'), so it goes on to super untouched.
    @Deprecated("Flutter's own plugins still use the same callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (usb.onActivityResult(requestCode, resultCode, data)) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    // Already running (launchMode is singleTop), so a second "play X on Mehfil"
    // arrives here rather than through onCreate.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val q = voiceQuery(intent) ?: return
        val ch = voice
        if (ch != null) ch.invokeMethod("play", q) else pendingVoiceQuery = q
    }

    /**
     * The phrase inside an OS media voice-search intent, or null if this intent
     * isn't one.
     *
     * MEDIA_PLAY_FROM_SEARCH is the standard contract every Android voice agent
     * uses to start a media app from speech — Bixby, Assistant, Bixby Routines,
     * launchers and car head units. The agent may send the whole phrase in
     * SearchManager.QUERY, or split it into title/artist/album/genre extras
     * (EXTRA_MEDIA_FOCUS says which), so both shapes are read and the pieces
     * joined back into something searchable.
     */
    private fun voiceQuery(intent: Intent?): String? {
        if (intent == null) return null
        val isVoice = when (intent.action) {
            MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH,
            MediaStore.INTENT_ACTION_MEDIA_SEARCH,
            Intent.ACTION_SEARCH,
            "com.google.android.gms.actions.SEARCH_ACTION" -> true
            else -> false
        }
        if (!isVoice) return null
        val parts = listOfNotNull(
            intent.getStringExtra(MediaStore.EXTRA_MEDIA_TITLE),
            intent.getStringExtra(MediaStore.EXTRA_MEDIA_ARTIST),
            intent.getStringExtra(MediaStore.EXTRA_MEDIA_ALBUM),
            intent.getStringExtra(MediaStore.EXTRA_MEDIA_GENRE),
        ).filter { it.isNotBlank() }
        // The free-text query is the better search string when we have it; the
        // structured extras are the fallback (and are what a car unit sends).
        val query = intent.getStringExtra(SearchManager.QUERY)
            ?.takeIf { it.isNotBlank() }
            ?: parts.joinToString(" ").takeIf { it.isNotBlank() }
        return query?.trim()
    }

    /** Whether this launcher will take a pin request at all. */
    private fun pinSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            AppWidgetManager.getInstance(this)?.isRequestPinAppWidgetSupported == true
        } catch (e: Exception) {
            false
        }
    }

    /** Raise the launcher's own "Add widget?" prompt. True = it was raised. */
    private fun requestPin(provider: Class<*>): Boolean {
        if (!pinSupported()) return false
        return try {
            AppWidgetManager.getInstance(this)
                ?.requestPinAppWidget(ComponentName(this, provider), null, null) == true
        } catch (e: Exception) {
            false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        voice = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, voiceChannel)
            .also { ch ->
                ch.setMethodCallHandler { call, result ->
                    when (call.method) {
                        // Dart collects whatever we were launched with, once.
                        "pending" -> {
                            result.success(pendingVoiceQuery)
                            pendingVoiceQuery = null
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        // Is the phone in battery saver? Dart drops the decorative effects when
        // it is — see services/perf.dart. Queried rather than pushed: it is read
        // at launch and again whenever the app comes back to the front, and
        // nobody toggles battery saver often enough to need a broadcast
        // receiver running for it.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, powerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveMode" -> result.success(isPowerSaveMode())
                    else -> result.notImplemented()
                }
            }
        // The phone's own time zone, as an IANA name ("Asia/Kolkata"). Dart
        // cannot read one for itself — DateTime.now().timeZoneName is "IST" or
        // "GMT+05:30", which the timezone database cannot look up — and without
        // it every scheduled notification is built in UTC, so the 9am hello
        // arrived at half past two. See services/device_zone.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, deviceChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "zone" -> result.success(java.util.TimeZone.getDefault().id)
                    // What Android says about a downloaded APK: its package,
                    // versionCode and whether its signer matches this install.
                    "apkInfo" -> result.success(apkInfo(call.argument<String>("path").orEmpty()))
                    "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    // The phone's audio-output picker (speaker / Bluetooth / wired).
                    "outputSwitcher" -> result.success(OutputSwitcher.show(this))
                    /**
                     * OPEN A PAGE IN A REAL BROWSER, EVEN ON OUR OWN DOMAIN.
                     *
                     * Mehfil is a verified app-link handler for its website, so
                     * a plain ACTION_VIEW on one of our own URLs comes straight
                     * back to this activity — that is the loop the in-app web
                     * view exists to avoid. But a page the app has no screen
                     * for (/download, say) belongs in a browser, with its
                     * address bar and the person's own sign-ins.
                     *
                     * So resolve the browsers explicitly — query who would
                     * handle a neutral http: URL, which only browsers do, and
                     * name one on the intent. An intent with a package set
                     * skips app-link matching entirely, so it cannot come back
                     * to us. Returns false when the phone has no browser at
                     * all, and Dart falls back to the in-app view rather than
                     * swallowing the tap.
                     */
                    "openInBrowser" -> {
                        val url = call.argument<String>("url").orEmpty()
                        result.success(if (url.isEmpty()) false else openInBrowser(url))
                    }
                    else -> result.notImplemented()
                }
            }
        /**
         * ADDING A HOME-SCREEN WIDGET FROM INSIDE THE APP.
         *
         * Most people never find the launcher's widget drawer, so the Widgets
         * screen asks the LAUNCHER to pin one instead: `requestPinAppWidget`
         * puts up the launcher's own "Add widget?" prompt. It is API 26+, and
         * a launcher may refuse to support it at all (the older ones, and some
         * Chinese skins), which `isRequestPinAppWidgetSupported` reports — so
         * the screen asks before it offers the button, and falls back to
         * telling people where the widget drawer is.
         *
         * The result of the prompt never comes back: the API takes an optional
         * callback and the platform does not say whether the person said yes.
         * `pin` therefore answers "the prompt was raised", never "a widget was
         * added", and the screen says exactly that.
         */
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, widgetsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "supported" -> result.success(pinSupported())
                    "pin" -> {
                        val which = call.argument<String>("which")
                        val provider = when (which) {
                            "playlists" -> MehfilPlaylistsProvider::class.java
                            "now" -> MehfilWidgetProvider::class.java
                            else -> null
                        }
                        if (provider == null) {
                            result.error("unknown", "No widget named $which", null)
                        } else {
                            result.success(requestPin(provider))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // "Is a drive plugged in, and put these files on it" — see UsbExport.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UsbExport.CHANNEL)
            .setMethodCallHandler { call, result -> usb.handle(call, result) }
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

    // Android's own battery saver. No permission needed, and it already means
    // "the user has asked everything to do less", so the app does not need a
    // setting of its own to duplicate it.
    private fun isPowerSaveMode(): Boolean = try {
        (getSystemService(Context.POWER_SERVICE) as PowerManager).isPowerSaveMode
    } catch (_: Exception) {
        false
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
