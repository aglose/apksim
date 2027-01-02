// The device-difference probe as an app of its own (docs/conformance.md "Device-difference probe"): a running instance's
// application context and an Activity, beside the test run's target context (:app's DeviceProbeTest). Not a screen of the
// test app, which is the AOT training workload. src/shared is the probe itself, and a source folder of :app's androidTest too.
// No libraries, so it stays a small APK that starts fast.
plugins {
  alias(libs.plugins.android.application)
}

android {
  namespace = "dev.apksim.probe"
  compileSdk = 37
  defaultConfig {
    applicationId = "dev.apksim.probe"
    minSdk = 34
    targetSdk = 36
    versionCode = 1
    versionName = "1.0"
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
  sourceSets.getByName("main").kotlin.directories.add("src/shared/kotlin")
}

kotlin {
  jvmToolchain(17)
}
