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
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation("com.google.android.gms:play-services-wearable:18.2.0")
}
