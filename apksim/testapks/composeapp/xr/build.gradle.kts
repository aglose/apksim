// An app for a headset (scripts/xr-check.sh, docs/internals/xr.md): panels placed with Jetpack SceneCore, the room's planes
// and anchors from ARCore for Jetpack XR, and a second screen written with Jetpack Compose for XR.
// The `minified` build is R8's: apksim answers the libraries' natives by class name, so an app whose classes are renamed
// has to work too.
plugins {
  alias(libs.plugins.android.application)
  alias(libs.plugins.compose.compiler)
}

android {
  namespace = "dev.apksim.xrfixture"
  compileSdk = 37
  defaultConfig {
    applicationId = "dev.apksim.xrfixture"
    minSdk = 34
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
  implementation(libs.androidx.xr.scenecore)
  implementation(libs.androidx.xr.arcore)
  implementation(libs.androidx.xr.compose)
  // The headset's own system library: R8 has to know it, or it renames what the library implements of it.
  compileOnly(libs.android.extensions.xr)
}
