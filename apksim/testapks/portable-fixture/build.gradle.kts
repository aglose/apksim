plugins {
  id("com.android.application") version "9.1.1"
}

android {
  namespace = "dev.apksim.portable"
  compileSdk = 37
  defaultConfig {
    minSdk = 33
    targetSdk = 36
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

dependencies {
  implementation("com.google.guava:guava:33.2.1-android")
  implementation("androidx.core:core-ktx:1.17.0")
  implementation("androidx.datastore:datastore-preferences:1.1.7")
  implementation("androidx.health:health-services-client:1.1.0")
  implementation("com.google.firebase:firebase-messaging:25.0.0")
  implementation("com.google.android.gms:play-services-wearable:18.2.0")
}
