package dev.apksim.probe

import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationManager
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.location.LocationManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Bundle
import android.os.Environment
import android.os.Process
import android.os.StatFs
import android.os.storage.StorageManager
import android.telephony.TelephonyManager
import android.util.SparseArray
import android.view.Display
import android.view.InputDevice
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.accessibility.CaptioningManager
import android.view.inputmethod.InputMethodManager
import java.util.Optional

/**
 * The generated part of the device-difference probe: every system service the SDK names, and every public getter without arguments of
 * it and of the objects an app goes on to, from the lists scripts/gen-probe-sweep.py takes from android.jar ([SweepList], so
 * no hidden member is read even where, as on apksim, reflection would show it).
 *
 * Keys: `svc.NAME` (the service's class, or null), `svc.NAME.getter`, `svcname.CLASS` (Context.getSystemServiceName), `obj.LABEL`
 * and `obj.LABEL.member` (an object the sweep went on to; `.field` without a getter's name), `static.CLASS.getter`, `sticky.NAME`.
 * Values: null, non-null, a boolean, `>0`, `0`, `<0`, `empty` and `non-empty` (text, arrays, collections), `EXCEPTION:Class`, `TIMEOUT`.
 */
internal class Sweep(private val context: Context, private val read: (String, () -> Any?) -> Unit) {
  private val members = SweepList.MEMBERS.associate { l -> l.split(' ').let { it[0] to it.drop(1) } }

  fun run() {
    for (c in SweepList.MANAGERS) read("svcname." + c.removePrefix("android.")) { context.getSystemServiceName(Class.forName(c)) }
    val named = SweepList.MANAGERS.mapNotNull { c -> runCatching { context.getSystemServiceName(Class.forName(c)) }.getOrNull() }
    for (name in (SweepList.SERVICES.toList() + named).toSortedSet()) {
      read("svc.$name") { context.getSystemService(name)?.javaClass?.name }
      val service = runCatching { context.getSystemService(name) }.getOrNull() ?: continue
      getters("svc.$name", service)
    }
    for (l in SweepList.STATICS) {
      val (c, getters) = l.split(' ').let { it[0] to it.drop(1) }
      for (g in getters) {
        if ("$c.$g" in SKIP) continue
        read("static.${c.substringAfterLast('.')}.$g") { norm(Class.forName(c).getMethod(g).invoke(null)) }
      }
    }
    objects()
    stickies()
  }

  /** The members the SDK gives [o]'s class, its superclasses and its interfaces. */
  private fun getters(label: String, o: Any) {
    val from = sortedMapOf<String, String>()
    fun walk(c: Class<*>?) {
      if (c == null) return
      for (m in members[c.name].orEmpty()) if (m !in from) from[m] = c.name
      walk(c.superclass)
      c.interfaces.forEach(::walk)
    }
    walk(o.javaClass)
    for ((m, c) in from) {
      val name = m.removePrefix(".")
      if ("$c.$name" in SKIP) continue
      if (m.startsWith(".")) read("$label.$name") { norm(Class.forName(c).getField(name).get(o)) }
      else read("$label.$m") { norm(Class.forName(c).getMethod(m).invoke(o)) }
    }
  }

  private fun <T : Any> obj(label: String, get: () -> T?): T? {
    val o = runCatching(get).getOrNull()
    // Asked again where a value is recorded, for the exception's class: null, non-null or what it throws.
    read("obj.$label") { if (get() == null) "null" else "non-null" }
    if (o != null) getters("obj.$label", o)
    return o
  }

  private inline fun <reified T : Any> service(): T = context.getSystemService(T::class.java)!!

  private fun objects() {
    val pm = context.packageManager
    obj("context") { context }
    obj("resources") { context.resources }
    obj("configuration") { context.resources.configuration }
    obj("displayMetrics") { context.resources.displayMetrics }
    obj("assets") { context.assets }
    obj("contentResolver") { context.contentResolver }
    obj("packageManager") { pm }
    obj("packageInstaller") { pm.packageInstaller }
    val all = PackageManager.GET_ACTIVITIES or PackageManager.GET_PERMISSIONS or PackageManager.GET_SIGNING_CERTIFICATES or
      PackageManager.GET_META_DATA or PackageManager.GET_SERVICES or PackageManager.GET_PROVIDERS or PackageManager.GET_RECEIVERS
    val info = obj("packageInfo") { pm.getPackageInfo(context.packageName, all) }
    obj("signingInfo") { info!!.signingInfo }
    obj("applicationInfo") { context.applicationInfo }
    obj("installSourceInfo") { pm.getInstallSourceInfo(context.packageName) }

    val display = obj("display") { service<DisplayManager>().getDisplay(Display.DEFAULT_DISPLAY) }
    obj("display.mode") { display!!.mode }
    obj("display.cutout") { display!!.cutout }
    obj("display.hdrCapabilities") { display!!.hdrCapabilities }
    obj("display.deviceProductInfo") { display!!.deviceProductInfo }
    val wm = service<WindowManager>()
    val metrics = obj("windowMetrics") { wm.currentWindowMetrics }
    obj("windowMetrics.insets") { metrics!!.windowInsets }
    obj("maximumWindowMetrics") { wm.maximumWindowMetrics }
    obj("viewConfiguration") { ViewConfiguration.get(context) }

    val cm = service<ConnectivityManager>()
    obj("network") { cm.activeNetwork }
    obj("networkCapabilities") { cm.getNetworkCapabilities(cm.activeNetwork) }
    obj("linkProperties") { cm.getLinkProperties(cm.activeNetwork) }
    @Suppress("DEPRECATION") obj("networkInfo") { cm.activeNetworkInfo }
    val wifi = service<WifiManager>()
    @Suppress("DEPRECATION") obj("wifiInfo") { wifi.connectionInfo }
    @Suppress("DEPRECATION") obj("dhcpInfo") { wifi.dhcpInfo }
    obj("bluetoothAdapter") { service<BluetoothManager>().adapter }
    val tm = service<TelephonyManager>()
    obj("serviceState") { tm.serviceState }
    obj("signalStrength") { tm.signalStrength }

    val am = service<ActivityManager>()
    obj("memoryInfo") { ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) } }
    obj("myProcess") { am.runningAppProcesses!!.first { it.pid == Process.myPid() } }
    obj("deviceConfigurationInfo") { am.deviceConfigurationInfo }
    obj("notificationPolicy") { service<NotificationManager>().notificationPolicy }

    val audio = service<AudioManager>()
    obj("audioOutput") { audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).first() }
    obj("audioInput") { audio.getDevices(AudioManager.GET_DEVICES_INPUTS).first() }
    val sensors = service<SensorManager>()
    for ((n, t) in listOf("accelerometer" to Sensor.TYPE_ACCELEROMETER, "gyroscope" to Sensor.TYPE_GYROSCOPE, "light" to Sensor.TYPE_LIGHT,
      "magneticField" to Sensor.TYPE_MAGNETIC_FIELD, "pressure" to Sensor.TYPE_PRESSURE, "proximity" to Sensor.TYPE_PROXIMITY,
      "rotationVector" to Sensor.TYPE_ROTATION_VECTOR, "gravity" to Sensor.TYPE_GRAVITY, "stepCounter" to Sensor.TYPE_STEP_COUNTER,
    )) obj("sensor.$n") { sensors.getDefaultSensor(t) }
    val location = service<LocationManager>()
    obj("location.gps") { location.getProviderProperties(LocationManager.GPS_PROVIDER) }
    obj("location.network") { location.getProviderProperties(LocationManager.NETWORK_PROVIDER) }
    obj("inputMethod") { service<InputMethodManager>().inputMethodList.first() }
    obj("inputDevice") { InputDevice.getDevice(InputDevice.getDeviceIds().first()) }
    obj("captionStyle") { service<CaptioningManager>().userStyle }
    obj("storageVolume") { service<StorageManager>().primaryStorageVolume }
    obj("statFs.files") { StatFs(context.filesDir.path) }
    @Suppress("DEPRECATION") obj("statFs.external") { StatFs(Environment.getExternalStorageDirectory().path) }
    obj("user") { Process.myUserHandle() }

    if (context is Activity) {
      val window = obj("window") { context.window }
      obj("window.attributes") { window!!.attributes }
      obj("window.insetsController") { window!!.insetsController }
      obj("window.rootInsets") { window!!.decorView.rootWindowInsets }
      obj("activityInfo") { pm.getActivityInfo(context.componentName, 0) }
    }
  }

  /** Broadcasts a device keeps (sticky ones): whether registerReceiver(null, ...) answers the last one, and its extras. */
  private fun stickies() {
    for ((name, action) in listOf(
      "ringerMode" to AudioManager.RINGER_MODE_CHANGED_ACTION, "headset" to AudioManager.ACTION_HEADSET_PLUG,
      "hdmiAudio" to AudioManager.ACTION_HDMI_AUDIO_PLUG, "sco" to AudioManager.ACTION_SCO_AUDIO_STATE_UPDATED,
      "noisy" to AudioManager.ACTION_AUDIO_BECOMING_NOISY, "screenOn" to Intent.ACTION_SCREEN_ON, "powerConnected" to Intent.ACTION_POWER_CONNECTED,
      "storageLow" to @Suppress("DEPRECATION") Intent.ACTION_DEVICE_STORAGE_LOW, "usb" to "android.hardware.usb.action.USB_STATE",
      "wifiP2p" to "android.net.wifi.p2p.CONNECTION_STATE_CHANGE", "scanResults" to WifiManager.SCAN_RESULTS_AVAILABLE_ACTION,
      "simState" to "android.intent.action.SIM_STATE_CHANGED", "serviceState" to "android.intent.action.SERVICE_STATE",
      "bootCompleted" to Intent.ACTION_BOOT_COMPLETED, "bluetoothState" to "android.bluetooth.adapter.action.STATE_CHANGED",
    )) read("sticky.$name") { norm(sticky(action)) }
    for (extra in listOf(
      BatteryManager.EXTRA_STATUS, BatteryManager.EXTRA_PLUGGED, BatteryManager.EXTRA_BATTERY_LOW, BatteryManager.EXTRA_ICON_SMALL,
      BatteryManager.EXTRA_CYCLE_COUNT, BatteryManager.EXTRA_CHARGING_STATUS,
    )) read("sticky.battery.extra.$extra") { @Suppress("DEPRECATION") norm(sticky(Intent.ACTION_BATTERY_CHANGED)!!.extras!!.get(extra)) }
    for ((n, p) in listOf(
      "capacity" to BatteryManager.BATTERY_PROPERTY_CAPACITY, "chargeCounter" to BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER,
      "currentNow" to BatteryManager.BATTERY_PROPERTY_CURRENT_NOW, "currentAverage" to BatteryManager.BATTERY_PROPERTY_CURRENT_AVERAGE,
      "energyCounter" to BatteryManager.BATTERY_PROPERTY_ENERGY_COUNTER, "status" to BatteryManager.BATTERY_PROPERTY_STATUS,
    )) read("obj.battery.$n") { norm(service<BatteryManager>().getLongProperty(p)) }
  }

  private fun sticky(action: String): Intent? = context.registerReceiver(null, IntentFilter(action))

  private fun norm(v: Any?): String = when (v) {
    null -> "null"
    is Boolean -> v.toString()
    is Number -> v.toDouble().let { if (it > 0) ">0" else if (it < 0) "<0" else if (it.isNaN()) "NaN" else "0" }
    is CharSequence -> size(v.length)
    is Collection<*> -> size(v.size)
    is Map<*, *> -> size(v.size)
    is SparseArray<*> -> size(v.size())
    is Bundle -> size(v.size())
    is Optional<*> -> size(if (v.isPresent) 1 else 0)
    else -> if (v.javaClass.isArray) size(java.lang.reflect.Array.getLength(v)) else "non-null"
  }

  private fun size(n: Int) = if (n == 0) "empty" else "non-empty"

  companion object {
    /** SDK members the sweep leaves out (CLASS.member), with the reason: it blocks, it changes state, or a device does not agree with itself. */
    val SKIP: Map<String, String> = mapOf(
      "android.net.ConnectivityManager.isDefaultNetworkActive" to "changes with the radio's activity: true and false on the same emulator, by the time since the last packet",
    )
  }
}
