allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Use the NDK that is actually installed for the app AND every plugin module
// (e.g. :jni), instead of Flutter's default (28.2.13676358). That default can't
// be auto-installed on this machine: sdkmanager now forwards to the new Android
// CLI, which rejects the "ndk;<version>" package name. To go back to Flutter's
// default, install NDK 28.2.13676358 from Android Studio's SDK Manager and
// delete this block.
// Must stay above evaluationDependsOn(":app") so the hook is registered before
// any module is evaluated (and before AGP's own afterEvaluate reads ndkVersion).
val installedNdkVersion = "30.0.16248370"
subprojects {
    afterEvaluate {
        val android = extensions.findByType(
            com.android.build.api.dsl.CommonExtension::class.java
        )
        android?.ndkVersion = installedNdkVersion
        // Some plugins (e.g. flutter_ringtone_player) still compile against
        // Android 33, but the AndroidX libraries they pull in need 34+.
        val sdk = android?.compileSdk
        if (sdk != null && sdk < 34) android.compileSdk = 36
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
