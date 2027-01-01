// An app with a screen on AI glasses (scripts/glasses-check.sh, docs/internals/glasses.md): its phone activity starts one
// on the glasses' display with Jetpack Projected, written with Jetpack Compose Glimmer.
// The `minified` build is R8's: the app's half of the glasses' services is found by its interfaces' names, not its classes'.
plugins {
  alias(libs.plugins.android.application)
  alias(libs.plugins.compose.compiler)
}

android {
  namespace = "dev.apksim.glassesfixture"
  compileSdk = 37
  defaultConfig {
    applicationId = "dev.apksim.glassesfixture"
    minSdk = 36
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
  buildFeatures {
    compose = true
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

dependencies {
  implementation(platform(libs.androidx.compose.bom))
  implementation(libs.androidx.activity.compose)
  implementation(libs.androidx.compose.material3)
  implementation(libs.androidx.xr.projected)
  implementation(libs.androidx.xr.glimmer)
}
