// Code an app loads at run time (DexLoadingTest): this module's APK is an asset of the test app's test APK
// (app/build.gradle.kts, pluginAsset), which the tests copy out and hand to DexClassLoader, PathClassLoader,
// DelegateLastClassLoader and InMemoryDexClassLoader. Plain Java, no libraries. A debug APK still has several DEX
// files (R, the plugin's classes, :plugin-part's, what D8 adds), and the tests load them all as one path.
plugins {
  alias(libs.plugins.android.application)
}

android {
  namespace = "dev.apksim.plugin"
  compileSdk = 36
  defaultConfig {
    applicationId = "dev.apksim.plugin"
    minSdk = 26
    targetSdk = 36
    versionCode = 1
    versionName = "1.0"
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

dependencies {
  implementation(project(":plugin-part"))
}

// No Kotlin in this module: the build would still add its standard library, 2.5 MB of DEX the plugin never uses.
configurations.configureEach {
  exclude(group = "org.jetbrains.kotlin")
}
