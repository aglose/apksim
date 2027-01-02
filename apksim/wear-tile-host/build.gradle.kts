plugins {
  id("com.android.application") version "9.1.1"
}

android {
  namespace = "dev.apksim.tilehost"
  compileSdk = 37
  defaultConfig {
    minSdk = 33
    targetSdk = 36
  }
  // Release only: R8 leaves the part of protolayout, Guava and Kotlin that drawing a tile uses.
  buildTypes {
    release {
      isMinifyEnabled = true
      isShrinkResources = true
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
      signingConfig = signingConfigs.getByName("debug")
    }
  }
  // The renderer's own entry points are for a watch's system UI, which this stands in for.
  lint { disable += "RestrictedApi" }
}

dependencies {
  implementation("androidx.wear.tiles:tiles:1.6.2")
  implementation("androidx.wear.tiles:tiles-proto:1.6.2")
  implementation("androidx.wear.protolayout:protolayout:1.4.2")
  implementation("androidx.wear.protolayout:protolayout-expression:1.4.2")
  implementation("androidx.wear.protolayout:protolayout-expression-pipeline:1.4.2")
  implementation("androidx.wear.protolayout:protolayout-proto:1.4.2")
  implementation("androidx.wear.protolayout:protolayout-renderer:1.4.2")
  implementation("androidx.glance.wear:wear-core:1.0.0-alpha25")
  implementation("androidx.compose.remote:remote-core:1.0.0-alpha26")
  implementation("androidx.compose.remote:remote-player-core:1.0.0-alpha26")
  implementation("androidx.compose.remote:remote-player-view:1.0.0-alpha26")
  // 1.3 for the colour settings that a face's style can have since then, which 1.2.1 cannot read; it has no stable release.
  implementation("androidx.wear.watchface:watchface-data:1.3.0-alpha07")
  implementation("com.google.guava:guava:33.2.1-android")
}
