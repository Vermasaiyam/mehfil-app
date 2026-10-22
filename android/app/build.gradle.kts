import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase's google-services plugin would FAIL the build if google-services.json
// is missing, so it is applied only when the file exists. Before Firebase is set
// up the app builds and ships as a guest-only, local-only player; drop the file
// in and accounts light up. Mirrors the website's "no config = no-op".
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
    // Crashlytics rides on the same config: native crash capture + symbol
    // mapping for the release APK. Same guard, same reason.
    apply(plugin = "com.google.firebase.crashlytics")
}

// Release signing (same pattern as ecommerce_app): a key.properties file — never
// committed — supplies the keystore. Present in CI (written from secrets) and on
// a release machine; absent everywhere else, where the build falls back to debug
// signing so `flutter run` still works.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasKeystore = keystorePropertiesFile.exists()
if (hasKeystore) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "ai.mehfil.mehfil_app"
    compileSdk = flutter.compileSdkVersion
    // Pinned to the highest NDK any plugin (just_audio, audio_service, …) asks
    // for; they are backward-compatible, and leaving it on the Flutter default
    // triggered a mismatch warning at build.
    ndkVersion = "27.0.12077973"

    compileOptions {
        // flutter_local_notifications (the come-back reminder) needs core library
        // desugaring for java.time on older Android.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "ai.mehfil.mehfil_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 23
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Patrol E2E runner (integration_test/app_test.dart). Inert for normal
        // app builds — only used by `patrol test`.
        testInstrumentationRunner = "pl.leancode.patrol.PatrolJUnitRunner"
        testInstrumentationRunnerArguments["clearPackageData"] = "true"
    }

    testOptions {
        execution = "ANDROIDX_TEST_ORCHESTRATOR"
    }

    signingConfigs {
        if (hasKeystore) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String?
                keyPassword = keystoreProperties["keyPassword"] as String?
                storeFile = (keystoreProperties["storeFile"] as String?)?.let { file(it) }
                storePassword = keystoreProperties["storePassword"] as String?
            }
        }
    }

    buildTypes {
        release {
            // Real release signing when a keystore is present (CI, release box);
            // debug keys otherwise so `flutter run --release` still works locally.
            signingConfig = if (hasKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Minify is deliberately OFF for now. R8 strips classes reached only
            // by reflection (which just_audio / audio_service / youtube_explode
            // use), and that can only be caught on a real device — which this
            // build has not been tested on yet. Turn it on with proper keep
            // rules once the app has been exercised on hardware.
            isMinifyEnabled = false
            isShrinkResources = false
            // Upload native symbols so a SIGSEGV comes back as function names
            // instead of a bare address (the vivo V2576 crash on 21 Oct 2026 was
            // `libflutter.so 0x4cb254` and could not be read). Guarded like the
            // plugin itself: the extension only exists when Crashlytics was
            // applied. This maps the libraries this build produces — the engine
            // ships libflutter.so already stripped, so a frame inside the engine
            // still needs that engine's symbols.zip uploaded by hand. It also
            // adds a network step to `flutter build apk --release`: no network,
            // no release build.
            if (file("google-services.json").exists()) {
                configure<com.google.firebase.crashlytics.buildtools.gradle.CrashlyticsExtension> {
                    nativeSymbolUploadEnabled = true
                }
            }
        }
    }
}

dependencies {
    // Backports java.time etc. so flutter_local_notifications runs on older
    // Android — required once core library desugaring is enabled above.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Patrol E2E: the test orchestrator, used only by `patrol test`.
    androidTestUtil("androidx.test:orchestrator:1.5.1")
    // MediaBrowserCompat / MediaControllerCompat (android.support.v4.media.*) so
    // the widget can drive the running audio_service session — see
    // WidgetActionReceiver. audio_service uses this internally but doesn't expose
    // it to the app module.
    implementation("androidx.media:media:1.7.0")
    // Crashlytics NDK: the Flutter plugin only brings the Java SDK, so a native
    // crash (ExoPlayer, the engine — a SIGSEGV/SIGABRT that kills the process
    // with no Dart error) would go unreported without this. Same Firebase BoM
    // version firebase_core pins.
    implementation(platform("com.google.firebase:firebase-bom:33.16.0"))
    implementation("com.google.firebase:firebase-crashlytics-ndk")
}

flutter {
    source = "../.."
}
