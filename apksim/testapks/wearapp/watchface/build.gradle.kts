// The watch face side of the Wear fixture, an app of its own: androidx.wear.watchface has classes of the same names as
// com.google.android.support:wearable, which the app beside it uses.
plugins {
  id("com.android.application")
}

android {
  namespace = "dev.apksim.watchface"
  compileSdk = 37
  defaultConfig {
    minSdk = 33
    targetSdk = 36
  }
}

dependencies {
  implementation("androidx.wear.watchface:watchface:1.2.1")
  implementation("androidx.wear.watchface:watchface-data:1.2.1")  // the control service's AIDL, for LateControl
  implementation("androidx.wear.watchface:watchface-complications-data-source:1.3.0")
}
