// A second app for cross-app checks (docs/multi-app.md phase 3, scripts/crossapp-check.py): the test app's
// apksim://crossapp screen asks it for an answer with startActivityForResult, and it shows the question and answers;
// the same screen binds its PeerService and calls it through AIDL (phase 4).
// Plain framework views, no libraries, so it stays a small APK that starts fast.
plugins {
  alias(libs.plugins.android.application)
}

android {
  namespace = "dev.apksim.peer"
  compileSdk = 36
  defaultConfig {
    applicationId = "dev.apksim.peer"
    minSdk = 26
    targetSdk = 36
    versionCode = 1
    versionName = "1.0"
  }
  buildFeatures {
    aidl = true  // IPeerService, bound by the test app (phase 4)
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}
