// A watch face without code, as those in the Watch Face Format are. FormatFace in :watchface draws it, a stand-in for Google's
// runtime, and reads no more of the format than the one attribute that is here.
plugins {
  id("com.android.application")
}

android {
  namespace = "dev.apksim.formatface"
  compileSdk = 37
  defaultConfig {
    minSdk = 33
    targetSdk = 36
  }
  // Kotlin's library would be in it.
  enableKotlin = false
}
