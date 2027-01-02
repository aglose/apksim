package dev.apksim.composeapp

import android.Manifest
import android.annotation.SuppressLint
import android.app.Application
import android.bluetooth.BluetoothManager
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.view.Choreographer
import android.view.Display
import android.view.Gravity
import android.view.WindowManager
import android.widget.FrameLayout

/**
 * The app's Application. The androidTest runner swaps in a subclass (HarnessRunner). It records what onCreate sees,
 * before any test code runs: the network ConnectivityManager reports (NetworkActivity shows it: apksim's
 * --network-profile offline must hold from before onCreate), AndroidIdTest's and InstallPermissionsTest's values, and
 * the device identity (DeviceIdentityTest; logged as "identity: ..." for running instances), the animator scale
 * (AnimScaleOptionTest), and the data slot's Settings value and /sdcard file (SlotStateActivity).
 */
open class ComposeApp : Application() {
  /** Singletons of the app's, made when first asked for and kept as long as the process (ApplicationCallbacksTest). */
  val held = HashMap<String, Any>()

  /**
   * With `--jvm -Ddev.apksim.testapp.crash_in_attach=true` (apksim only: a device has no such property), throws here,
   * before onCreate: apksim must crash as a device does, FATAL EXCEPTION and the process ended (issue 104).
   */
  override fun attachBaseContext(base: android.content.Context) {
    super.attachBaseContext(base)
    densityAtAttach = base.resources.displayMetrics.densityDpi
    brightnessAtAttach = try { Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) } catch (e: Settings.SettingNotFoundException) { null }
    statAtAttach = readProc("stat")
    val attachProbe = java.io.File(base.filesDir, "apksim-attach-probe.txt")
    try { attachProbe.writeText("written-in-attach") } catch (_: Exception) {}
    val serial = Build.SERIAL
    val androidId = Settings.Secure.getString(base.contentResolver, Settings.Secure.ANDROID_ID)
    val pkgInfo = try { base.packageManager.getPackageInfo(base.packageName, 0) } catch (_: Exception) { null }
    val installTime = pkgInfo?.firstInstallTime ?: 0L
    val updateTime = pkgInfo?.lastUpdateTime ?: 0L
    val curId = "$serial $androidId $installTime"
    val saved = java.io.File(base.filesDir, "apksim-attach-id.txt").takeIf { it.exists() }?.readText()
    val savedState = when {
      saved == null -> "missing"
      saved == curId -> "same"
      else -> "changed"
    }
    val idOk = !serial.isNullOrEmpty() && serial != "unknown"
        && androidId != null && androidId.matches(Regex("[0-9a-f]{16}"))
        && installTime > 0 && updateTime >= installTime
    attachIdSnapshot = curId
    attachAtStart = "id=${if (idOk) "set" else "unset"} saved=$savedState updated=${if (updateTime > installTime) "yes" else "no"}"
    if (System.getProperty(CRASH_IN_ATTACH).toBoolean()) throw IllegalStateException("thrown in attachBaseContext")
  }

  @SuppressLint("HardwareIds", "MissingPermission")
  override fun onCreate() {
    super.onCreate()
    // With `--jvm -Ddev.apksim.testapp.toast_on_create=TEXT` (ToastListenerTest; apksim only) onCreate shows a toast: one a
    // listener of an earlier test's UiAutomation must not hear.
    System.getProperty("dev.apksim.testapp.toast_on_create")?.let { android.widget.Toast.makeText(this, it, android.widget.Toast.LENGTH_SHORT).show() }
    networkAtStart = GreetingClient.connectivity(getSystemService(ConnectivityManager::class.java))
    androidIdAtCreate = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
    // Another app of the device is installed before this one's first line, as on a device (apksim's --peer).
    peerAtCreate = try { packageManager.getPackageInfo("dev.apksim.peer", 0); true } catch (e: Exception) { false }
    vibrateAtCreate = checkSelfPermission(Manifest.permission.VIBRATE)
    providerBeforeCreate = StartupProvider.created
    // A device or emulator refuses an app without privileged access (SecurityException); apksim answers.
    serialAtCreate = try { Build.getSerial() } catch (e: SecurityException) { null }
    cameraAnyAtCreate = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
    modelAtCreate = Build.MODEL
    cutoutTopAtCreate = getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY).cutout?.safeInsetTop ?: 0
    // isEnabled() needs no permission on API 31+ (@RequiresNoPermission), but the app must start whatever a device says.
    bluetoothOnAtCreate = try {
      getSystemService(BluetoothManager::class.java)?.adapter?.isEnabled
    } catch (e: SecurityException) {
      Log.w("ComposeApp", "bluetooth: unknown ($e)")
      null
    }
    animScaleAtCreate = android.animation.ValueAnimator.getDurationScale()
    Log.i("ComposeApp", "identity: serial=$serialAtCreate SERIAL=${Build.SERIAL} camera.any=$cameraAnyAtCreate " +
        "model=$modelAtCreate release=${Build.VERSION.RELEASE} bluetooth=$bluetoothOnAtCreate")
    // apksim's `--prop debug.apksim.launch=VALUE` (scripts/prop-check.py reads the line); native code sees the same.
    // Only in apksim's default engine: the ART one has no --prop.
    propAtCreate = launchProperty()
    if (propAtCreate != "") {
      Log.i("ComposeApp", "property: java=[$propAtCreate] native=[${PropertyFixture.read("debug.apksim.launch")?.get(0)}] brand=${Build.BRAND} init=${propAtInit == propAtCreate} " +
          "display=[${PropertyFixture.read("ro.build.display.id")?.get(0)}]")
    }
    uiAtCreate = describeUi(this)
    Log.i("ComposeApp", "ui: $uiAtCreate")
    slotAtCreate = SlotStateActivity.describe(this)
    dataAtCreate = SlotStateActivity.describeData(this)
    val attachProbe = java.io.File(filesDir, "apksim-attach-probe.txt")
    attachFileAtCreate = if (attachProbe.takeIf { it.exists() }?.readText() == "written-in-attach") "ok" else "missing"
    attachProbe.delete()
    if (packageManager.hasSystemFeature(LAUNCH_OVERLAY)) addLaunchOverlay()
    if (packageManager.hasSystemFeature(FRAME_MONITOR)) monitorFrames()
    listenForTheNetwork()
    listenForFlags()
    listenForTheDisplay()
  }

  /** How far the display's cutout reaches down in onCreate, 0 without one (DisplayDetailsTest, `--cutout`). */
  var cutoutTopAtCreate = 0
    private set

  /** The display's rotation at each change since onCreate (DisplayDetailsTest; logged for adb-check.py). */
  val displayRotations = ArrayList<Int>()

  private fun listenForTheDisplay() {
    val displays = getSystemService(DisplayManager::class.java)
    displays.registerDisplayListener(object : DisplayManager.DisplayListener {
      override fun onDisplayAdded(id: Int) {}
      override fun onDisplayRemoved(id: Int) {}
      override fun onDisplayChanged(id: Int) {
        if (id != Display.DEFAULT_DISPLAY) return
        displayRotations += displays.getDisplay(id).rotation
        Log.i("ComposeApp", "display: rotation ${displayRotations.last()}")
      }
    }, null)
  }

  /**
   * A debug flag-override receiver as apps have (`am broadcast -a dev.apksim.testapp.SET_FLAG --es name X --ez value true`),
   * registered in onCreate: apksim's `--broadcast` must reach it before the first activity (log: "flag NAME=VALUE").
   */
  private fun listenForFlags() {
    val receiver = object : android.content.BroadcastReceiver() {
      override fun onReceive(c: android.content.Context, i: android.content.Intent) {
        Log.i("ComposeApp", "flag ${i.getStringExtra("name")}=${i.getBooleanExtra("value", false)} n=${i.getIntExtra("n", -1)}")
        resultCode = 7
        // Like a debug receiver that dumps its flags for `adb shell cat` (issue 408: a page reads it with `cat`), and a
        // symlink out of the folder that a page must not be able to follow.
        try {
          val f = java.io.File(filesDir, "flags.txt")
          f.writeText("${i.getStringExtra("name")}=${i.getBooleanExtra("value", false)} source=override\n")
          // The most that a tab's shell answers with, and one byte more, which it says was cut.
          java.io.File(filesDir, "full.txt").writeText("x".repeat(256 * 1024))
          java.io.File(filesDir, "over.txt").writeText("x".repeat(256 * 1024 + 1))
          val link = java.io.File(filesDir, "link-out").toPath()
          java.nio.file.Files.deleteIfExists(link)
          java.nio.file.Files.createSymbolicLink(link, java.nio.file.Paths.get("/etc/hosts"))
          // A file inside the data folder but outside the readable ones, and a link to it from files/.
          val prefs = java.io.File(dataDir, "shared_prefs").apply { mkdirs() }
          java.io.File(prefs, "x.xml").writeText("<map/>")
          val inLink = java.io.File(filesDir, "link-in").toPath()
          java.nio.file.Files.deleteIfExists(inLink)
          java.nio.file.Files.createSymbolicLink(inLink, java.io.File(prefs, "x.xml").toPath())
        } catch (e: Exception) {
          Log.w("ComposeApp", "flags dump failed: $e")
        }
      }
    }
    registerReceiver(receiver, android.content.IntentFilter("dev.apksim.testapp.SET_FLAG"), RECEIVER_EXPORTED)
  }

  /**
   * A network callback registered in onCreate, as an app's connectivity monitor does: a running instance installs the
   * host's networks after onCreate, and the callback must still hear of them (apksim://system-sources shows it).
   */
  private fun listenForTheNetwork() {
    startupNetwork.value = null
    val cm = getSystemService(ConnectivityManager::class.java)
    val request = android.net.NetworkRequest.Builder().addCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET).build()
    cm.registerNetworkCallback(request, object : ConnectivityManager.NetworkCallback() {
      override fun onAvailable(network: android.net.Network) { startupNetwork.value = "available" }
    })
    // What a monitor registered here hears first: on a connected device, never "lost" or "down" before "up".
    startupHeard.clear()
    cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
      override fun onAvailable(network: android.net.Network) { synchronized(startupHeard) { startupHeard += "default up" } }
      override fun onLost(network: android.net.Network) { synchronized(startupHeard) { startupHeard += "default lost" } }
    })
    @Suppress("DEPRECATION")
    val receiver = object : android.content.BroadcastReceiver() {
      override fun onReceive(c: android.content.Context, i: android.content.Intent) {
        val heard = when (i.action) {
          ConnectivityManager.CONNECTIVITY_ACTION ->
            if (i.getBooleanExtra(ConnectivityManager.EXTRA_NO_CONNECTIVITY, false)) "connectivity down" else "connectivity up"
          else -> {
            val info = i.getParcelableExtra<android.net.NetworkInfo>(android.net.wifi.WifiManager.EXTRA_NETWORK_INFO)
            if (info?.isConnected == true) "wifi up" else "wifi down"
          }
        }
        synchronized(startupHeard) { startupHeard += heard }
      }
    }
    @Suppress("DEPRECATION")
    val filter = android.content.IntentFilter(ConnectivityManager.CONNECTIVITY_ACTION)
      .apply { addAction(android.net.wifi.WifiManager.NETWORK_STATE_CHANGED_ACTION) }
    registerReceiver(receiver, filter, RECEIVER_EXPORTED)
  }

  /**
   * With `--feature dev.apksim.testapp.launch_overlay`: an empty overlay window added from a window context before
   * any activity, as some apps add one (a ComposeView that never gets content), so it is the bottom window and stays
   * 0x0. apksim's first frame waited for the bottom window to be laid out, and the screen stayed black (issue 83).
   */
  private fun addLaunchOverlay() {
    val type = WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
    val context = try {
      createWindowContext(getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY), type, null)
    } catch (e: Exception) {
      Log.w("ComposeApp", "launch overlay: no window context ($e), using the application")
      this
    }
    val params = WindowManager.LayoutParams(
        WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT, type,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
        PixelFormat.TRANSLUCENT)
    params.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
    context.getSystemService(WindowManager::class.java).addView(FrameLayout(context), params)
    Log.i("ComposeApp", "launch overlay added")
  }

  /**
   * With `--feature dev.apksim.testapp.frame_monitor`: a frame callback that posts itself again from every frame, for as
   * long as the process lives, as performance SDKs started in onCreate measure the frame rate. apksim emptied the main
   * queue before its loop had the frames, each callback queued the next, and the launch never ended (issue 1149).
   */
  private fun monitorFrames() {
    var frames = 0
    val start = android.os.SystemClock.uptimeMillis()
    Choreographer.getInstance().postFrameCallback(object : Choreographer.FrameCallback {
      override fun doFrame(frameTimeNanos: Long) {
        if (++frames == 30) Log.i("ComposeApp", "frame monitor: 30 frames in ${android.os.SystemClock.uptimeMillis() - start} ms")
        Choreographer.getInstance().postFrameCallback(this)
      }
    })
    Log.i("ComposeApp", "frame monitor started")
  }

  companion object {
    const val FRAME_MONITOR = "dev.apksim.testapp.frame_monitor"
    const val LAUNCH_OVERLAY = "dev.apksim.testapp.launch_overlay"
    const val CRASH_IN_ATTACH = "dev.apksim.testapp.crash_in_attach"
    /** ConnectivityManager's default network in Application.onCreate, or null before it ran. */
    @JvmStatic var networkAtStart: String? = null
    /** Whether PackageManager knew the peer fixture (dev.apksim.peer) in onCreate: CrossAppActivity shows it. */
    @Volatile var peerAtCreate = false
    /** ValueAnimator's duration scale in onCreate (AnimScaleOptionTest: apksim's --anim-scale holds from before it). */
    @Volatile var animScaleAtCreate: Float? = null
    /** A setting every device has, in attachBaseContext (DeviceDefaultsTest); null if there was none. */
    @Volatile var brightnessAtAttach: Int? = null
    private fun readProc(name: String): String? =
      try { java.io.RandomAccessFile(java.io.File("/proc/self/$name"), "r").use { it.readLine() } } catch (e: java.io.IOException) { null }
    /** /proc/self/stat and cmdline in this class's static initializer, before there is an Application (ProcFilesTest). */
    val statAtClassInit: String? = readProc("stat")
    val cmdlineAtClassInit: String? = readProc("cmdline")
    /** Whether a temporary file opened there has its name in /proc/self/fd (`apksim://slot`), or why not. */
    val openFileAtClassInit: String = try {
      val file = java.io.File(System.getProperty("java.io.tmpdir"), "open-at-class-init")
      val mode = android.os.ParcelFileDescriptor.MODE_READ_WRITE or android.os.ParcelFileDescriptor.MODE_CREATE
      android.os.ParcelFileDescriptor.open(file, mode).use {
        val said = android.system.Os.readlink("/proc/self/fd/${it.fd}")
        file.delete()
        if (said.endsWith("/open-at-class-init")) "named" else said
      }
    } catch (e: Exception) { "$e" }
    /** /proc/self/stat in attachBaseContext, as a startup metrics library opens it (ProcFilesTest); null if it could not. */
    @Volatile var statAtAttach: String? = null
    @Volatile var densityAtAttach: Int = 0
    /** [describeUi] in onCreate. */
    @Volatile var uiAtCreate: String? = null

    /** What kind of device the app is told it is on: an app may decide it is a TV's once, in onCreate. */
    fun describeUi(c: android.content.Context): String {
      val ui = c.getSystemService(android.app.UiModeManager::class.java)
      val info = c.getSystemService(android.app.ActivityManager::class.java).deviceConfigurationInfo
      return "type=${ui.currentModeType} night=${ui.nightMode} touch=${info.reqTouchScreen} navigation=${info.reqNavigation}"
    }

    @Volatile var androidIdAtCreate: String? = null
    @Volatile var vibrateAtCreate: Int? = null
    @Volatile var providerBeforeCreate = false
    @Volatile var serialAtCreate: String? = null
    @Volatile var cameraAnyAtCreate: Boolean? = null
    @Volatile var modelAtCreate: String? = null
    /** The system property debug.apksim.launch in onCreate, "" without one (apksim's --prop; DeviceIdentityTest). */
    @Volatile var propAtCreate = ""
    /** The same in this class's static initializer, before there is an Application. */
    val propAtInit = launchProperty()
    private fun launchProperty() = if (Build.FINGERPRINT == "robolectric") systemProperty("debug.apksim.launch") else ""
    /** "available" once the callback listenForTheNetwork registered heard of a network. */
    val startupNetwork = kotlinx.coroutines.flow.MutableStateFlow<String?>(null)
    /** What a default callback and a connectivity/Wi-Fi receiver registered in onCreate heard, in order. */
    val startupHeard = mutableListOf<String>()
    /** The slot's Settings value and /sdcard file in onCreate (SlotStateActivity, apksim://slot). */
    @Volatile var slotAtCreate: String? = null
    /** The preference and file of the app's own that onCreate found (apksim's --data-file; SlotStateActivity). */
    @Volatile var dataAtCreate: String? = null
    /** What attachBaseContext saw of the persistent slot and device identity, and whether onCreate still saw the file it wrote. */
    @Volatile var attachIdSnapshot: String? = null
    @Volatile var attachAtStart: String? = null
    @Volatile var attachFileAtCreate: String? = null
    /** BluetoothAdapter.isEnabled() in onCreate (null: no adapter, or the device refused: "unknown"). */
    @Volatile var bluetoothOnAtCreate: Boolean? = null
  }
}
