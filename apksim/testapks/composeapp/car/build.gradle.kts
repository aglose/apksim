// A car app (scripts/car-check.sh, docs/internals/car-apps.md): a CarAppService with a screen for each kind of template
// the `car` command's host draws, and a map of its own. No launcher activity, as an app for the car alone may have none.
// The `minified` build is R8's: the host reads what the library sends, so an app whose classes are renamed works too.
plugins {
  alias(libs.plugins.android.application)
}

android {
  namespace = "dev.apksim.car"
  compileSdk = 36
  defaultConfig {
    applicationId = "dev.apksim.car"
    minSdk = 26
    targetSdk = 36
    versionCode = 1
    versionName = "1.0"
  }
  buildTypes {
    create("minified") {
      isMinifyEnabled = true
      signingConfig = signingConfigs.getByName("debug")
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
    }
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

dependencies {
  implementation(libs.androidx.car.app)
}
