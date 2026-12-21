plugins {
  id("com.android.application") version "9.1.1"
}

android {
  namespace = "dev.apksim.fusedloc"
  compileSdk = 36

  defaultConfig {
    applicationId = "dev.apksim.fusedloc"
    minSdk = 26
    targetSdk = 36
    versionCode = 1
    versionName = "1.0"
  }

  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

dependencies {
  implementation("com.google.android.gms:play-services-location:21.3.0")
}
