plugins {
    id("com.android.application") version "9.1.1"
}

android {
    namespace = "dev.apksim.wearablefixture"
    compileSdk = 36

    defaultConfig {
        applicationId = "dev.apksim.wearablefixture"
        minSdk = 26
        targetSdk = 35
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
    // -PwearableClient=20.0.1 for another release of the client
    val client = providers.gradleProperty("wearableClient").getOrElse("18.2.0")
    implementation("com.google.android.gms:play-services-wearable:$client")
    implementation("androidx.wear:wear-remote-interactions:1.2.0")
    androidTestImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
}
