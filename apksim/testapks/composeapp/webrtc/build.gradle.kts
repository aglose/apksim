// libwebrtc in an app (scripts/webrtc-check.py): H.264 over a real peer connection, decoded and drawn in a TextureView.
// An app of its own, because the test app must stay without org.webrtc: launches of it show runtime code that only
// works in apps that bring libwebrtc (docs/internals/media.md "Video").
plugins {
  alias(libs.plugins.android.application)
}

android {
  namespace = "dev.apksim.webrtc"
  compileSdk = 36
  defaultConfig {
    applicationId = "dev.apksim.webrtc"
    minSdk = 26
    targetSdk = 36
    versionCode = 1
    versionName = "1.0"
    ndk {
      abiFilters += listOf("arm64-v8a", "x86_64")
    }
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

dependencies {
  implementation(libs.stream.webrtc.android)
}
