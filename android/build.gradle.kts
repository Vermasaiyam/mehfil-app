allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Some Flutter plugins still declare an old compileSdk (ota_update pins 28),
// which breaks RELEASE resource linking with "resource android:attr/lStar not
// found" — lStar is an API-31 attribute a transitive androidx dependency needs,
// invisible to a module compiling against 28. Bump any Android subproject that
// compiles below 34 up to a modern SDK so the whole build links against one
// recent android.jar. compileSdk is only what a module COMPILES against, so
// raising it is backwards-compatible; minSdk is untouched.
//
// Registered BEFORE evaluationDependsOn(":app") below, which would otherwise
// evaluate the subprojects first and make this afterEvaluate too late to attach.
subprojects {
    afterEvaluate {
        val androidExt = extensions.findByType(com.android.build.gradle.BaseExtension::class.java)
        if (androidExt != null) {
            val current = androidExt.compileSdkVersion?.removePrefix("android-")?.toIntOrNull() ?: 0
            if (current in 1..33) {
                androidExt.compileSdkVersion(34)
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
