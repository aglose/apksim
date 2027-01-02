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
    testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
  }
  buildFeatures { compose = true }
}

dependencies {
  implementation("androidx.activity:activity-compose:1.13.0")
  implementation("androidx.wear:wear-input:1.2.0")
  // The library before androidx.wear, for its RotaryEncoder alone: @aar leaves out the support libraries it names.
  implementation("com.google.android.support:wearable:2.9.0@aar")
  implementation("androidx.wear.compose:compose-foundation:1.7.2")
  implementation("androidx.wear:wear-ongoing:1.1.1")
  implementation("androidx.health:health-services-client:1.1.0")
  androidTestImplementation("androidx.test:runner:1.7.0")
  androidTestImplementation("androidx.test.ext:junit:1.3.0")
  // Not the tile host's versions (wear-tile-host/): an app's own copy is any.
  implementation("androidx.wear.tiles:tiles:1.5.0")
  implementation("androidx.wear.protolayout:protolayout:1.3.0")
  implementation("androidx.glance.wear:wear:1.0.0-alpha25")
  implementation("com.google.guava:guava:33.2.1-android")
  compileOnly("com.google.android.wearable:wearable:2.9.0")
}
