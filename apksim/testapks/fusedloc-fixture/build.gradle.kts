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
    testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
  }

  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
}

dependencies {
  val client = providers.gradleProperty("locationClient").getOrElse("21.3.0")
  implementation("com.google.android.gms:play-services-location:$client")
  androidTestImplementation("junit:junit:4.13.2")
  androidTestImplementation("androidx.test:runner:1.6.2")
  androidTestImplementation("androidx.test.ext:junit:1.2.1")
}
