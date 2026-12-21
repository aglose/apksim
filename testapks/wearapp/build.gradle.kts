plugins {
  id("com.android.application") version "9.1.1"
  id("org.jetbrains.kotlin.plugin.compose") version "2.3.20"
}

android {
  namespace = "dev.apksim.wearapp"
  compileSdk = 37
  defaultConfig {
    minSdk = 33
    targetSdk = 36
  }
  buildFeatures { compose = true }
}

dependencies {
  implementation("androidx.activity:activity-compose:1.13.0")
  implementation("androidx.wear.compose:compose-foundation:1.7.2")
  compileOnly("com.google.android.wearable:wearable:2.9.0")
}
