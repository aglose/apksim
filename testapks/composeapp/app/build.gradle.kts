plugins {
  alias(libs.plugins.android.application)
  alias(libs.plugins.compose.compiler)
  alias(libs.plugins.kotlin.serialization)
  alias(libs.plugins.ksp)
}

// -Papksim.targetSdk=28 builds the same app targeting that SDK (docs/conformance.md) into app/build-t28/ (APKs
// app-t28-debug.apk and app-t28-debug-androidTest.apk under outputs/apk/); without the property nothing changes.
// Any target works, below minSdk too (README "One framework level" was measured this way at 1, 4, 9, 13, 14, 19, 21, 28 and 36).
// A folder of its own, as AGP deletes the other APKs of an outputs folder when it packages one.
val apksimTargetSdk = (findProperty("apksim.targetSdk") as String?)?.let {
  it.toIntOrNull() ?: throw GradleException("-Papksim.targetSdk must be a number, not '$it'")
}
if (apksimTargetSdk != null) {
  base.archivesName.set("app-t$apksimTargetSdk")
  layout.buildDirectory.set(layout.projectDirectory.dir("build-t$apksimTargetSdk"))
  // src/t28/AndroidManifest.xml, if there is one for the target, is the debug variant's manifest, which AGP merges over the main one (debug builds only: a release build with
  // the property gets the target without the overlay).
  // Below 31 without one of its own, src/t28's (the legacy Bluetooth permissions are what any target under 31 declares).
  val overlay = listOf("src/t$apksimTargetSdk", "src/t28").map { file("$it/AndroidManifest.xml") }
    .firstOrNull { it.exists() && (it.parentFile.name == "t$apksimTargetSdk" || apksimTargetSdk < 31) }
  if (overlay != null) {
    extensions.configure<com.android.build.api.dsl.ApplicationExtension> {
      sourceSets.getByName("debug").manifest.srcFile(overlay)
    }
  }
}

// -Papksim.mocks=dexmaker builds a test APK of src/androidTestDexmaker alone into app/build-dexmaker/: Dexmaker's inline
// mock maker cannot be in one APK with MockK and mockito-android, which bring files of the same names.
val dexmaker = findProperty("apksim.mocks") == "dexmaker"
if (dexmaker) layout.buildDirectory.set(layout.projectDirectory.dir("build-dexmaker"))

android {
  namespace = "dev.apksim.composeapp"
  compileSdk = 37
  defaultConfig {
    applicationId = "dev.apksim.composeapp"
    minSdk = 26
    targetSdk = apksimTargetSdk ?: 36
    versionCode = 1
    versionName = "1.0"
    testInstrumentationRunner = if (dexmaker) "androidx.test.runner.AndroidJUnitRunner" else "dev.apksim.composeapp.HarnessRunner"
  }

  buildTypes {
    release {
      isMinifyEnabled = false
      proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
    }
    // The release build through R8 (shrunk, optimized, renamed), which no other build type here is: what apksim's
    // inspection still says about an app whose Compose classes have no names (scripts/ui-inspect-check.py).
    create("minified") {
      initWith(getByName("release"))
      isMinifyEnabled = true
      setProguardFiles(listOf(getDefaultProguardFile("proguard-android-optimize.txt"), "minified-rules.pro"))
      signingConfig = signingConfigs.getByName("debug")
      matchingFallbacks += "release"
    }
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }
  buildFeatures {
    compose = true
    aidl = true  // the peer's IPeerService, for apksim://crossapp (its .aidl files are the peer's own, below)
    buildConfig = false
    shaders = false
  }

  sourceSets.getByName("main").aidl.srcDir("../peer/src/main/aidl")
  // The device-difference probe (DeviceProbeTest), shared with the :probe app.
  if (dexmaker) sourceSets.getByName("androidTest").kotlin.directories.run { clear(); add("src/androidTestDexmaker/kotlin") }
  else sourceSets.getByName("androidTest").kotlin.directories.add("../probe/src/shared/kotlin")

  packaging {
    resources {
      excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }
  }
}

kotlin {
  jvmToolchain(17)
}

// The :plugin module's APK as the test APK's asset "plugin.apk": code that DexLoadingTest loads at run time.
abstract class PluginAsset : DefaultTask() {
  @get:InputFile
  @get:PathSensitive(PathSensitivity.NONE)
  abstract val apk: RegularFileProperty

  @get:OutputDirectory
  abstract val out: DirectoryProperty

  @TaskAction
  fun copy() {
    val dir = out.get().asFile
    dir.deleteRecursively()
    dir.mkdirs()
    apk.get().asFile.copyTo(dir.resolve("plugin.apk"))
  }
}

val pluginAsset = tasks.register<PluginAsset>("pluginAsset") {
  dependsOn(":plugin:assembleDebug")
  apk.set(project(":plugin").layout.buildDirectory.file("outputs/apk/debug/plugin-debug.apk"))
}

androidComponents {
  onVariants { variant ->
    variant.androidTest?.sources?.assets?.addGeneratedSourceDirectory(pluginAsset, PluginAsset::out)
  }
}

dependencies {
  val composeBom = platform(libs.androidx.compose.bom)
  implementation(composeBom)
  androidTestImplementation(composeBom)

  // Exercise a restart that goes through a helper activity in another process.
  implementation("com.jakewharton:process-phoenix:3.0.0")
  implementation("com.google.code.gson:gson:2.11.0")

  // Core Android dependencies
  implementation(libs.androidx.core.ktx)
  // apksim://drawer: a DrawerLayout settles through ViewDragHelper's Scroller, with no animator (issue 215)
  implementation(libs.androidx.drawerlayout)
  // apksim://appcompat: resources read through AppCompat's per-context caches across a recreation
  implementation(libs.androidx.appcompat)
  // BottomSheetDialog (apksim://bottomsheet?kind=material).
  implementation(libs.material)
  implementation(libs.androidx.lifecycle.runtime.ktx)
  implementation(libs.androidx.activity.compose)

  // Arch Components
  implementation(libs.androidx.lifecycle.runtime.compose)
  implementation(libs.androidx.lifecycle.viewmodel.compose)

  // Compose
  implementation(libs.androidx.compose.ui)
  implementation(libs.androidx.compose.ui.tooling.preview)
  implementation(libs.androidx.compose.material3)
  implementation("androidx.compose.material:material-icons-core")
  // Window size classes: a navigation rail and a grid once the window is 600 dp wide (apksim: `device tablet`, `size`)
  implementation(libs.androidx.compose.material3.adaptive)
  // apksim://fold: WindowInfoTracker's folding feature (apksim's androidx.window.extensions stand-in)
  implementation(libs.androidx.window)
  // Video: the Settings tab's "Play clip" (HEVC + AAC through MediaCodec and AudioTrack)
  implementation(libs.androidx.media3.exoplayer)
  // apksim://camera: a CameraX preview and frame analysis on apksim's fake camera (--camera fake).
  implementation(libs.androidx.camera.camera2)
  implementation(libs.androidx.camera.lifecycle)
  implementation(libs.androidx.camera.view)
  // apksim://health, HealthConnectTest: Health Connect through AndroidX's client (apksim's stand-in, docs/health-connect.md)
  implementation(libs.androidx.health.connect.client)
  // Network: NetworkActivity fetches over HTTPS (apksim --network record/replay and conditions, docs/network.md)
  implementation(libs.okhttp)
  // apksim://grpc (GrpcActivity): gRPC over OkHttp's HTTP/2 against the fixture server (fixture/, scripts/media-protocols-check.py)
  implementation(libs.grpc.okhttp)
  implementation(libs.grpc.stub)
  // apksim://media?hls=URL: an HLS stream from the fixture server through Media3
  implementation(libs.androidx.media3.exoplayer.hls)
  implementation(libs.androidx.media3.datasource.okhttp)
  implementation(libs.androidx.media3.ui)
  // WebViewActivity and WebViewProviderTest use the AndroidX profile and feature APIs.
  implementation(libs.androidx.webkit)
  // Time zones: Joda-Time up to 2.10 reads user.timezone before the JDK's default (apksim://timezone, WallClockTest;
  // issue 91). 2.12 reads a property of its own instead, so this stays on 2.10.
  implementation(libs.joda.time)
  // LinkedSandboxActivity and JavaScriptSandboxTest: scripts in the WebView package's sandbox (issue 1378).
  implementation(libs.androidx.javascriptengine)
  // Tooling
  debugImplementation(libs.androidx.compose.ui.tooling)
  // Instrumented tests
  androidTestImplementation(libs.androidx.compose.ui.test.junit4)
  debugImplementation(libs.androidx.compose.ui.test.manifest)

  // Local tests: jUnit, coroutines, Android runner
  testImplementation(libs.junit)
  testImplementation(libs.kotlinx.coroutines.test)

  // Instrumented tests: jUnit rules and runners
  compileOnly(project(":plugin-part"))  // for MissingFixture
  androidTestCompileOnly(project(":plugin-part"))  // Pong, which is in neither APK: a class an app names and lacks
  androidTestImplementation(libs.androidx.test.core)
  androidTestImplementation(libs.androidx.test.ext.junit)
  androidTestImplementation(libs.androidx.test.runner)
  androidTestImplementation(libs.androidx.test.services.storage)
  // On a device, the Test Services APK serves Test Storage (RecordingListener, RunnerListenersTest); apksim answers it itself.
  androidTestUtil(libs.androidx.test.services)
  androidTestImplementation(libs.androidx.test.espresso.core)
  androidTestImplementation(libs.androidx.test.uiautomator)
  if (dexmaker) androidTestImplementation(libs.dexmaker.mockito.inline.extended) else androidTestImplementation(libs.mockito.android)
  // MockK: inline, object, static and constructor mocks, which on the JVM need Byte Buddy's agent (MockkTest).
  if (!dexmaker) androidTestImplementation(libs.mockk.android)
  // Conformance tests (docs/conformance.md): fragments and navigation as the libraries document them.
  implementation(libs.androidx.fragment.ktx)
  implementation(libs.androidx.lifecycle.process)
  implementation(libs.androidx.navigation.fragment.ktx)
  implementation(libs.androidx.navigation.compose)
  debugImplementation(libs.androidx.fragment.testing.manifest)
  androidTestImplementation(libs.androidx.fragment.testing)
  // Batch 2: RecyclerView and Espresso's RecyclerViewActions.
  implementation(libs.androidx.recyclerview)
  androidTestImplementation(libs.androidx.test.espresso.contrib)
  // Batch 3: WorkManager (in the app, so its startup initializer and job service are the app's, as on a device),
  // Room (the database is the tests' own, compiled by KSP), DataStore (in the app: in the test APK alone its tracing
  // classes were left out on a device, since the app had an older androidx.tracing) and espresso-intents.
  implementation(libs.androidx.work.runtime.ktx)
  implementation(libs.androidx.room.runtime)  // WorkManager's own Room, at the tests' version
  androidTestImplementation(libs.androidx.work.testing)
  androidTestImplementation(libs.androidx.room.ktx)
  kspAndroidTest(libs.androidx.room.compiler)
  implementation(libs.androidx.datastore.preferences)  // in the app, as an app that uses it has it
  androidTestImplementation(libs.androidx.test.espresso.intents)

  // Navigation
  
  
  
}
