package dev.apksim.composeapp.upgrade

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Rect
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.ParcelUuid
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.records.metadata.DataOrigin
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.test.core.app.ActivityScenario
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import dev.apksim.composeapp.BleActivity
import dev.apksim.composeapp.BluetoothActivity
import dev.apksim.composeapp.HealthActivity
import dev.apksim.composeapp.NotifyActivity
import dev.apksim.composeapp.SensorsActivity
import dev.apksim.composeapp.SystemBarsActivity
import dev.apksim.composeapp.TimeZoneActivity
import dev.apksim.composeapp.canSetSystemBars
import java.time.Instant
import java.time.ZoneOffset
import java.time.temporal.ChronoUnit
import java.util.Collections
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.sqrt
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Screens fed by system services: connectivity, Bluetooth and BLE, Health Connect, sensors, system bars, notifications,
 * the time zone, permissions, broadcasts and WorkManager, each checked by what the screen says and by how often
 * and in which order its callbacks came. Tests of apksim's scripted hardware skip on a device; the others pass on one.
 */
@RunWith(AndroidJUnit4::class)
class ServicesUpgradeTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context: Context = instrumentation.targetContext
  private val main = Handler(Looper.getMainLooper())
  private val onApksim = Build.FINGERPRINT == "robolectric"
  private val cm get() = context.getSystemService(ConnectivityManager::class.java)

  private fun apksimOnly(what: String) = assumeTrue("$what: apksim only", onApksim)

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }.trim()
  }

  /** Polls [done] for up to [seconds]; SystemClock.sleep also moves apksim's simulated clock, so timers come due. */
  private fun waitFor(what: () -> String, seconds: Int = 15, done: () -> Boolean) {
    val deadline = System.nanoTime() + seconds * 1_000_000_000L
    while (!done()) {
      if (System.nanoTime() > deadline) throw AssertionError("timed out waiting for ${what()}")
      SystemClock.sleep(20)
      instrumentation.waitForIdleSync()
      Thread.sleep(5)
    }
  }

  /** Lets [ms] pass, running what it brings. */
  private fun pass(ms: Long) {
    for (i in 0 until ms / 100) {
      SystemClock.sleep(100)
      instrumentation.waitForIdleSync()
      Thread.sleep(2)
    }
    instrumentation.waitForIdleSync()
  }

  /** The text of every TextView the user can see in the activity, top to bottom. */
  private fun <A : Activity> ActivityScenario<A>.lines(): List<String> {
    val out = mutableListOf<String>()
    fun walk(v: View) {
      if (v is TextView && v.isShown && v.getGlobalVisibleRect(Rect()) && v.text.isNotEmpty()) out += v.text.toString()
      if (v is ViewGroup) for (i in 0 until v.childCount) walk(v.getChildAt(i))
    }
    onActivity { walk(it.window.decorView) }
    return out
  }

  private fun <A : Activity> ActivityScenario<A>.waitForLine(line: String, seconds: Int = 15) =
    waitFor({ "\"$line\" in ${lines()}" }, seconds) { line in lines() }

  private fun <A : Activity> ActivityScenario<A>.line(prefix: String): String {
    waitFor({ "a line \"$prefix...\" in ${lines()}" }) { lines().any { it.startsWith(prefix) } }
    return lines().first { it.startsWith(prefix) }
  }

  private fun view(uri: String, activity: Class<out Activity>) =
    Intent(Intent.ACTION_VIEW, Uri.parse(uri)).setClass(context, activity)

  /** A plain activity with one label per name, which a test's callbacks write to. */
  private class Board(val scenario: ActivityScenario<ComponentActivity>, names: List<String>) {
    private val labels = HashMap<String, TextView>()

    init {
      scenario.onActivity { a ->
        a.setContentView(LinearLayout(a).apply {
          orientation = LinearLayout.VERTICAL
          gravity = android.view.Gravity.CENTER
          for (n in names) addView(TextView(a).apply { textSize = 18f; text = "$n: -"; labels[n] = this })
        })
      }
    }

    /** On the main thread. */
    fun add(name: String, event: String) {
      val l = labels.getValue(name)
      l.text = if (l.text == "$name: -") "$name: $event" else "${l.text} $event"
    }

    fun set(name: String, value: String) { labels.getValue(name).text = "$name: $value" }
  }

  private fun board(vararg names: String, test: ActivityScenario<ComponentActivity>.(Board) -> Unit) =
    ActivityScenario.launch(ComponentActivity::class.java).use { it.test(Board(it, names.toList())) }

  private fun grant(vararg permissions: String) {
    for (p in permissions) instrumentation.uiAutomation.grantRuntimePermission(context.packageName, p)
  }

  // ---- connectivity ----

  /**
   * The callbacks of one registration as words, network by network (a Mac may have several on Wi-Fi: a VPN over it
   * counts too), marking a value that repeats what the callback was last told.
   */
  private open class NetworkLog : ConnectivityManager.NetworkCallback() {
    private val events = LinkedHashMap<Network, MutableList<String>>()
    private val caps = HashMap<Network, NetworkCapabilities>()
    private val links = HashMap<Network, LinkProperties>()
    @Synchronized open fun add(n: Network, e: String) { events.getOrPut(n) { mutableListOf() } += e }
    @Synchronized fun of(n: Network?): List<String> = events[n].orEmpty().toList()
    @Synchronized fun all(): List<List<String>> = events.values.map { it.toList() }
    @Synchronized fun clear() { events.clear(); caps.clear(); links.clear() }
    override fun onAvailable(n: Network) = add(n, "available")
    override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) =
      add(n, if (caps.put(n, c) == c) "SAME-capabilities" else "capabilities")
    override fun onLinkPropertiesChanged(n: Network, l: LinkProperties) = add(n, if (links.put(n, l) == l) "SAME-link" else "link")
    override fun onBlockedStatusChanged(n: Network, blocked: Boolean) = add(n, if (blocked) "blocked" else "unblocked")
    override fun onLost(n: Network) { caps.remove(n); links.remove(n); add(n, "lost") }
  }

  private val announcement = listOf("available", "capabilities", "link", "unblocked")

  private fun wifiRequest() = NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build()

  /** ConnectivityManager.NetworkCallback.onAvailable: "will always immediately be followed by" those three calls. */
  @Test
  fun aNetworkIsAnnouncedOnceInTheDocumentedOrder() {
    val default = NetworkLog()
    val listen = NetworkLog()
    cm.registerDefaultNetworkCallback(default, main)
    cm.registerNetworkCallback(wifiRequest(), listen, main)
    try {
      val active = cm.activeNetwork
      for (log in listOf(default, listen)) waitFor({ "$active announced in ${log.all()}" }) { log.of(active).size >= 4 }
      pass(1_000)
      assertEquals("one default network: ${default.all()}", 1, default.all().size)
      for (events in default.all() + listen.all()) {
        assertEquals(announcement, events.take(4))
        // A device may tell of a real change later (the signal), never the network or an unchanged value again.
        val rest = events.drop(4)
        assertTrue("announced once, no repeats: $events", rest.all { it == "capabilities" || it == "link" })
        if (onApksim) assertEquals("nothing changed", listOf<String>(), rest)
      }
    } finally {
      cm.unregisterNetworkCallback(default)
      cm.unregisterNetworkCallback(listen)
    }
  }

  @Test
  fun anOnlineBannerFollowsTheNetworkAndAnUnregisteredOneStops() = board("banner", "stopped") { ui ->
    class Banner(val name: String) : ConnectivityManager.NetworkCallback() {
      override fun onAvailable(n: Network) = ui.add(name, "online")
      override fun onLost(n: Network) = ui.add(name, "offline")
    }
    val banner = Banner("banner")
    val stopped = Banner("stopped")
    // Mobile data would take over from Wi-Fi on a device; apksim's default radios have none.
    if (!onApksim) shell("svc data disable")
    try {
      cm.registerDefaultNetworkCallback(banner, main)
      cm.registerDefaultNetworkCallback(stopped, main)
      waitForLine("banner: online", 40)
      waitForLine("stopped: online")
      cm.unregisterNetworkCallback(stopped)
      shell("svc wifi disable")
      waitForLine("banner: online offline", 40)
      assertEquals(null, cm.activeNetwork)
      shell("svc wifi enable")
      waitForLine("banner: online offline online", 60)
      assertTrue(cm.getNetworkCapabilities(cm.activeNetwork)!!.hasTransport(NetworkCapabilities.TRANSPORT_WIFI))
      pass(500)
      assertEquals(listOf("banner: online offline online", "stopped: online"), lines())
    } finally {
      shell("svc wifi enable")
      if (!onApksim) shell("svc data enable")
      cm.unregisterNetworkCallback(banner)
    }
  }

  @Test
  fun eachSignalChangeReachesEveryCallbackOnce() {
    apksimOnly("`apksim network wifi signal`")
    board("default", "listen") { ui ->
      val active = cm.activeNetwork!!
      class Log(val name: String) : NetworkLog() {
        override fun add(n: Network, e: String) { if (n == active) ui.add(name, e) }
      }
      val default = Log("default")
      val listen = Log("listen")
      cm.registerDefaultNetworkCallback(default, main)
      cm.registerNetworkCallback(wifiRequest(), listen, main)
      try {
        var told = announcement.joinToString(" ")
        waitForLine("default: $told")
        waitForLine("listen: $told")
        for (dbm in listOf(-60, -75, -50)) {
          shell("apksim network wifi signal $dbm")
          pass(300)
          told += " capabilities"
          assertEquals("at $dbm dBm", listOf("default: $told", "listen: $told"), lines())
          assertEquals(dbm, cm.getNetworkCapabilities(cm.activeNetwork)!!.signalStrength)
        }
        shell("apksim network offline")
        pass(300)
        assertEquals(listOf("default: $told lost", "listen: $told lost"), lines())
        shell("apksim network online")
        pass(300)
        told += " lost " + announcement.joinToString(" ")
        assertEquals(listOf("default: $told", "listen: $told"), lines())
      } finally {
        shell("apksim network online")
        cm.unregisterNetworkCallback(default)
        cm.unregisterNetworkCallback(listen)
      }
    }
  }

  /** A callback registered again after it was unregistered is a new registration: announced afresh, once. */
  @Test
  fun aCallbackRegisteredAgainIsAnnouncedAgain() {
    val log = NetworkLog()
    val active = cm.activeNetwork
    repeat(2) { round ->
      log.clear()
      cm.registerNetworkCallback(wifiRequest(), log, main)
      waitFor({ "announcement ${round + 1} in ${log.all()}" }) { log.of(active).size >= 4 }
      cm.unregisterNetworkCallback(log)
      pass(300)
      assertEquals(announcement, log.of(active).take(4))
      assertEquals("${log.all()}", 1, log.of(active).count { it == "available" })
    }
  }

  // ---- Bluetooth and BLE ----

  @Test
  fun theBluetoothScreenFollowsTheAdapterThroughEachState() {
    if (!onApksim) shell("svc bluetooth enable")
    waitFor({ "the adapter on" }) { context.getSystemService(BluetoothManager::class.java).adapter.isEnabled }
    try {
      ActivityScenario.launch<BluetoothActivity>(view("apksim://bluetooth", BluetoothActivity::class.java)).use { s ->
        s.waitForLine("bluetooth: on, scanner yes")
        s.waitForLine("broadcasts: none")
        s.waitForLine("features: bluetooth yes, ble yes")
        shell("svc bluetooth disable")
        s.waitForLine("broadcasts: TURNING_OFF OFF", 30)
        assertTrue(s.lines().toString(), s.line("bluetooth: ").startsWith("bluetooth: off"))
        shell("svc bluetooth enable")
        s.waitForLine("broadcasts: TURNING_OFF OFF TURNING_ON ON", 30)
        s.waitForLine("bluetooth: on, scanner yes")
      }
    } finally {
      shell("svc bluetooth enable")
    }
  }

  private fun heartRateJourney(uri: String) {
    apksimOnly("a scripted peripheral")
    grant(*BleActivity.PERMISSIONS.toTypedArray())
    shell("apksim ble add heart-rate")
    ActivityScenario.launch<BleActivity>(view(uri, BleActivity::class.java)).use { s ->
      s.waitForLine("ble: found, connecting")
      s.waitForLine("found: apksim HR C0:FF:EE:00:18:0D -58 dBm")
      s.waitForLine("state: connected, 2 services")
      s.waitForLine("sensor: chest")
      s.waitForLine("mtu: 247")
      // Flags 00, then 200 bpm in one byte: above the preset's timeline (72 to 80), so it is the peak from here on.
      shell("apksim ble notify C0:FF:EE:00:18:0D 2A37 00C8")
      waitFor({ "a peak of 200 in ${s.lines()}" }) { s.lines().any { it.startsWith("heart rate: ") && it.endsWith("peak 200)") } }
      onView(withText("Write control point")).perform(click())
      s.waitForLine("write: status 0")
      assertTrue(shell("apksim ble").contains("written 2A39=01"))
      shell("apksim ble rssi C0:FF:EE:00:18:0D -71")
      onView(withText("Read RSSI")).perform(click())
      s.waitForLine("rssi: -71 dBm")
      onView(withText("Disconnect")).perform(click())
      s.waitForLine("state: disconnected (status 0)")
      val last = s.line("heart rate: ")
      pass(3_000)  // the timeline's period is a second
      assertEquals("no notification after the disconnect", last, s.line("heart rate: "))
    }
  }

  @Test
  fun theHeartRateScreenConnectsSubscribesAndDisconnects() = heartRateJourney("apksim://ble")

  @Test
  fun theHeartRateScreenWorksOnTheDeprecatedCallbacks() = heartRateJourney("apksim://ble?legacy=1")

  @Test
  fun aGattClientReconnectsOnceForEachRequest() {
    apksimOnly("a scripted peripheral")
    grant(*BleActivity.PERMISSIONS.toTypedArray())
    shell("apksim ble add heart-rate")
    val events = Collections.synchronizedList(mutableListOf<String>())
    val device = context.getSystemService(BluetoothManager::class.java).adapter.getRemoteDevice("C0:FF:EE:00:18:0D")
    val gatt = device.connectGatt(context, false, object : BluetoothGattCallback() {
      override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
        events += "${if (newState == BluetoothProfile.STATE_CONNECTED) "connected" else "disconnected"}($status)"
        if (newState == BluetoothProfile.STATE_CONNECTED) g.discoverServices()
      }
      override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
        events += "discovered(${g.getService(BleActivity.HEART_RATE_SERVICE).characteristics.size})"
      }
    })
    try {
      val link = listOf("connected(0)", "discovered(3)")
      waitFor({ "the first link in $events" }) { events.toList() == link }
      gatt.disconnect()
      waitFor({ "the disconnect in $events" }) { events.toList() == link + "disconnected(0)" }
      assertTrue(gatt.connect())
      waitFor({ "the second link in $events" }) { events.toList() == link + "disconnected(0)" + link }
    } finally {
      gatt.close()
    }
    val before = events.toList()
    shell("apksim ble remove C0:FF:EE:00:18:0D")
    pass(500)
    assertEquals("a closed client hears nothing", before, events.toList())
  }

  /** A run with --realtime-clock: a sleep takes its time, so what is repeated to catch a rare miss runs once. */
  private val realTime = InstrumentationRegistry.getArguments().getString("realtimeClock") == "true"

  private class Scan : ScanCallback() {
    val results: MutableList<ScanResult> = Collections.synchronizedList(mutableListOf())
    val batches: MutableList<List<ScanResult>> = Collections.synchronizedList(mutableListOf())
    override fun onScanResult(callbackType: Int, result: ScanResult) { results += result }
    override fun onBatchScanResults(r: MutableList<ScanResult>) { batches += r.toList() }
  }

  private val scanner get() = context.getSystemService(BluetoothManager::class.java).adapter.bluetoothLeScanner!!
  private val heartRate = listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(BleActivity.HEART_RATE_SERVICE)).build())

  /**
   * The scan runs from startScan on, whatever the app does next: a batch is due its report delay after the call, even
   * when all of that delay passes at once. Repeated, as a scan started late only misses it now and then. The delay is
   * the shortest a device takes: it raises a shorter one to 5 s, which apksim does not.
   */
  @Test
  fun aBatchIsDueItsReportDelayAfterStartScan() {
    apksimOnly("a scripted peripheral")
    grant(*BleActivity.PERMISSIONS.toTypedArray())
    shell("apksim ble add heart-rate")
    val settings = ScanSettings.Builder().setReportDelay(5_000).build()
    repeat(if (realTime) 1 else 15) { round ->
      val scan = Scan()
      scanner.startScan(heartRate, settings, scan)
      SystemClock.sleep(5_000)
      val deadline = System.nanoTime() + 2_000_000_000L
      while (scan.batches.isEmpty() && System.nanoTime() < deadline) {
        instrumentation.waitForIdleSync()
        Thread.sleep(10)
      }
      scanner.stopScan(scan)
      assertEquals("round ${round + 1}: the batch due after 5 s", 1, scan.batches.size)
      assertEquals("C0:FF:EE:00:18:0D", scan.batches[0][0].device.address)
      if (!realTime) pass(10_000)  // at most five scan starts in 30 s
    }
  }

  /** Stopped once it has reported: before its first result the scan may not be registered, and a stop can miss it. */
  @Test
  fun aScanStoppedAfterItsFirstResultReportsNothingMore() {
    apksimOnly("a scripted peripheral")
    grant(*BleActivity.PERMISSIONS.toTypedArray())
    shell("apksim ble add heart-rate")
    repeat(if (realTime) 1 else 10) { round ->
      val scan = Scan()
      scanner.startScan(heartRate, ScanSettings.Builder().build(), scan)
      waitFor({ "round ${round + 1}: the first result" }) { scan.results.isNotEmpty() }
      scanner.stopScan(scan)
      pass(300)  // what was on its way when it stopped
      val before = scan.results.size
      pass(if (realTime) 2_000 else 10_000)  // ten advertising intervals; at most five scan starts in 30 s
      assertEquals("round ${round + 1}: results after stopScan", before, scan.results.size)
    }
  }

  /** A scan that reports to a PendingIntent: the broadcast carries the results and their callback type until it is stopped. */
  @Test
  fun aPendingIntentScanBroadcastsItsResultsUntilItIsStopped() {
    apksimOnly("a scripted peripheral")
    grant(*BleActivity.PERMISSIONS.toTypedArray())
    shell("apksim ble add heart-rate")
    shell("apksim ble add battery")
    val action = "dev.apksim.upgrade.BLE_SCAN"
    val heard = Collections.synchronizedList(mutableListOf<String>())
    val receiver = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) {
        val results = i.getParcelableArrayListExtra(BluetoothLeScanner.EXTRA_LIST_SCAN_RESULT, ScanResult::class.java).orEmpty()
        heard += "${i.getIntExtra(BluetoothLeScanner.EXTRA_CALLBACK_TYPE, -1)} ${results.map { it.device.address }}"
      }
    }
    context.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
    val intent = PendingIntent.getBroadcast(context, 0, Intent(action).setPackage(context.packageName),
      PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    try {
      assertEquals(0, scanner.startScan(heartRate, ScanSettings.Builder().build(), intent))
      waitFor({ "two reports in $heard" }) { heard.size >= 2 }
      scanner.stopScan(intent)
      pass(300)  // what was on its way when it stopped
      val before = heard.toList()
      assertEquals("only the heart-rate sensor", setOf("${ScanSettings.CALLBACK_TYPE_ALL_MATCHES} [C0:FF:EE:00:18:0D]"), before.toSet())
      pass(5_000)
      assertEquals("nothing after stopScan", before, heard.toList())
    } finally {
      scanner.stopScan(intent)
      context.unregisterReceiver(receiver)
    }
  }

  /** Descriptors are read and written with their values, and a reliable write is echoed, then completed once it is executed. */
  @Test
  fun aGattClientReadsDescriptorsAndWritesReliably() {
    apksimOnly("a scripted peripheral")
    grant(*BleActivity.PERMISSIONS.toTypedArray())
    fun uuid(short: String) = UUID.fromString("0000$short-0000-1000-8000-00805F9B34FB")
    val address = "C0:FF:EE:00:00:71"
    val file = java.io.File(context.cacheDir, "upg-descriptors.json")
    file.writeText("""[{"address": "$address", "name": "described", "services": [{"uuid": "FFF0", "characteristics": [
      {"uuid": "FFF1", "properties": ["read", "write"], "value": "01"},
      {"uuid": "FFF2", "properties": ["notify"], "value": "02", "descriptors": [{"uuid": "2901", "value": "5458"}]}]}]}]""")
    shell("apksim ble add ${file.absolutePath}")
    val events = Collections.synchronizedList(mutableListOf<String>())
    fun hex(value: ByteArray) = value.joinToString("") { "%02X".format(it) }
    fun short(id: UUID) = id.toString().substring(4, 8).uppercase()
    val device = context.getSystemService(BluetoothManager::class.java).adapter.getRemoteDevice(address)
    val gatt = device.connectGatt(context, false, object : BluetoothGattCallback() {
      override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
        if (newState == BluetoothProfile.STATE_CONNECTED) g.discoverServices()
      }
      override fun onServicesDiscovered(g: BluetoothGatt, status: Int) { events += "discovered $status" }
      override fun onDescriptorRead(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int, value: ByteArray) {
        events += "descriptor ${short(d.uuid)} of ${short(d.characteristic.uuid)} is ${hex(value)} $status"
      }
      override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
        events += "descriptor ${short(d.uuid)} written $status"
      }
      override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
        events += "${short(c.uuid)} written $status"
      }
      override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray, status: Int) {
        events += "${short(c.uuid)} is ${hex(value)} $status"
      }
      override fun onReliableWriteCompleted(g: BluetoothGatt, status: Int) { events += "reliable write $status" }
    })
    fun expect(event: String, request: () -> Unit) {
      events.clear()
      request()
      waitFor({ "\"$event\" in $events" }) { events.isNotEmpty() }
      pass(200)
      assertEquals(listOf(event), events.toList())
    }
    try {
      waitFor({ "the services in $events" }) { "discovered 0" in events }
      val service = gatt.getService(uuid("FFF0"))
      val (value, notifying) = listOf("FFF1", "FFF2").map { service.getCharacteristic(uuid(it)) }
      val (label, switch) = listOf("2901", "2902").map { notifying.getDescriptor(uuid(it)) }
      expect("descriptor 2901 of FFF2 is 5458 0") { assertTrue(gatt.readDescriptor(label)) }
      expect("descriptor 2902 of FFF2 is 0000 0") { assertTrue(gatt.readDescriptor(switch)) }
      expect("descriptor 2902 written 0") { assertEquals(0, gatt.writeDescriptor(switch, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)) }
      expect("descriptor 2902 of FFF2 is 0100 0") { assertTrue(gatt.readDescriptor(switch)) }
      assertTrue(gatt.beginReliableWrite())
      expect("FFF1 written 0") {
        assertEquals(0, gatt.writeCharacteristic(value, byteArrayOf(0x0A, 0x0B), BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT))
      }
      expect("reliable write 0") { assertTrue(gatt.executeReliableWrite()) }
      expect("FFF1 is 0A0B 0") { assertTrue(gatt.readCharacteristic(value)) }
    } finally {
      gatt.close()
      shell("apksim ble remove $address")
    }
  }

  // ---- Health Connect ----

  /** The stored records on the screen; the totals of steps are HealthConnectTest's. */

  @Test
  fun theHealthScreenShowsTheStoredRecordsAndReadsAgainAfterAnInsert() {
    val pkg = context.packageName
    for (p in HealthActivity.PERMISSIONS + "android.permission.health.WRITE_SLEEP") shell("pm grant $pkg $p")
    val client = HealthConnectClient.getOrCreate(context)
    val own = setOf(DataOrigin(pkg))
    val now = Instant.now().truncatedTo(ChronoUnit.SECONDS)
    val woke = now.minus(2, ChronoUnit.HOURS)
    val runId = UUID.randomUUID().toString()
    fun beats(secondsAgo: Long, vararg bpm: Long): HeartRateRecord {
      val from = now.minusSeconds(secondsAgo)
      return HeartRateRecord(from, ZoneOffset.UTC, from.plusSeconds(60), ZoneOffset.UTC,
        bpm.mapIndexed { i, b -> HeartRateRecord.Sample(from.plusSeconds(i * 30L), b) }, Metadata.manualEntry())
    }
    var sentinelStepsId: String? = null
    var sentinelHrId: String? = null
    var sentinelSleepId: String? = null
    val createdHrIds = mutableListOf<String>()
    val createdSleepIds = mutableListOf<String>()
    val createdStepIds = LinkedHashSet<String>()
    val stepWindowStart = now.minusSeconds(600)
    var existingStepIds: Set<String>? = null
    try {
      // Pre-existing unrelated records for this package must survive setup, the screen's insert, and teardown.
      runBlocking {
        sentinelStepsId = client.insertRecords(listOf(StepsRecord(now.minusSeconds(400), ZoneOffset.UTC,
          now.minusSeconds(340), ZoneOffset.UTC, 42, Metadata.manualEntry("sentinel-steps-$runId", 1)))).recordIdsList.single()
        val sentinelHrTime = now.minus(12, ChronoUnit.HOURS)
        sentinelHrId = client.insertRecords(listOf(HeartRateRecord(sentinelHrTime, ZoneOffset.UTC,
          sentinelHrTime.plusSeconds(60), ZoneOffset.UTC, listOf(HeartRateRecord.Sample(sentinelHrTime, 55)),
          Metadata.manualEntry("sentinel-hr-$runId", 1)))).recordIdsList.single()
        sentinelSleepId = client.insertRecords(listOf(SleepSessionRecord(
          startTime = now.minus(30, ChronoUnit.HOURS), startZoneOffset = ZoneOffset.UTC,
          endTime = now.minus(24, ChronoUnit.HOURS), endZoneOffset = ZoneOffset.UTC,
          metadata = Metadata.manualEntry("sentinel-sleep-$runId", 1)))).recordIdsList.single()
      }
      try {
        runBlocking {
          createdHrIds += client.insertRecords(listOf(beats(600, 61, 133))).recordIdsList
          createdSleepIds += client.insertRecords(listOf(SleepSessionRecord(
            startTime = woke.minus(7 * 60 + 52, ChronoUnit.MINUTES), startZoneOffset = ZoneOffset.UTC,
            endTime = woke, endZoneOffset = ZoneOffset.UTC, metadata = Metadata.manualEntry()))).recordIdsList
        }
        ActivityScenario.launch<HealthActivity>(view("apksim://health", HealthActivity::class.java)).use { s ->
          s.waitForLine("health: available")
          s.waitForLine("permissions: 5 of 5 granted")
          s.waitForLine("sleep: 7 h 52 min last night")
          assertTrue("the latest sample: ${s.lines()}", s.line("heart rate: ").startsWith("heart rate: 133 bpm at "))
          runBlocking { createdHrIds += client.insertRecords(listOf(beats(120, 140, 88))).recordIdsList }
          existingStepIds = runBlocking {
            client.readRecords(ReadRecordsRequest(StepsRecord::class, TimeRangeFilter.after(stepWindowStart), own))
              .records.map { it.metadata.id }.toSet()
          }
          onView(withText("Insert 100 steps")).perform(click())
          s.waitForLine("inserted: 1 record")
          waitFor({ "the newer heart rate in ${s.lines()}" }) { s.lines().any { it.startsWith("heart rate: 88 bpm at ") } }
          val insertedSteps = runBlocking {
            client.readRecords(ReadRecordsRequest(StepsRecord::class, TimeRangeFilter.after(stepWindowStart), own))
              .records.filter { it.metadata.id !in existingStepIds!! }
          }
          createdStepIds += insertedSteps.map { it.metadata.id }
          assertEquals(listOf(100L), insertedSteps.map { it.count })
        }
      } finally {
        runBlocking {
          existingStepIds?.let { before ->
            createdStepIds += client.readRecords(ReadRecordsRequest(StepsRecord::class, TimeRangeFilter.after(stepWindowStart), own))
              .records.map { it.metadata.id }.filter { it !in before }
          }
          if (createdStepIds.isNotEmpty()) client.deleteRecords(StepsRecord::class, createdStepIds.toList(), emptyList())
          if (createdHrIds.isNotEmpty()) client.deleteRecords(HeartRateRecord::class, createdHrIds, emptyList())
          if (createdSleepIds.isNotEmpty()) client.deleteRecords(SleepSessionRecord::class, createdSleepIds, emptyList())
        }
      }
      // Every pre-existing sentinel survived, while the records created by this test were removed.
      runBlocking {
        assertEquals(42L, client.readRecord(StepsRecord::class, sentinelStepsId!!).record.count)
        assertEquals(listOf(55L), client.readRecord(HeartRateRecord::class, sentinelHrId!!).record.samples.map { it.beatsPerMinute })
        assertEquals(sentinelSleepId, client.readRecord(SleepSessionRecord::class, sentinelSleepId!!).record.metadata.id)
        val remainingSteps = client.readRecords(ReadRecordsRequest(StepsRecord::class, TimeRangeFilter.after(stepWindowStart), own))
          .records.map { it.metadata.id }.toSet()
        assertTrue("created steps should be cleaned up: $createdStepIds", createdStepIds.none { it in remainingSteps })
        val remainingHr = client.readRecords(ReadRecordsRequest(HeartRateRecord::class, TimeRangeFilter.after(now.minusSeconds(700)), own))
          .records.map { it.metadata.id }.toSet()
        assertTrue("created heart rate should be cleaned up: $createdHrIds", createdHrIds.none { it in remainingHr })
        val remainingSleep = client.readRecords(ReadRecordsRequest(SleepSessionRecord::class, TimeRangeFilter.after(woke.minus(10, ChronoUnit.HOURS)), own))
          .records.map { it.metadata.id }.toSet()
        assertTrue("created sleep should be cleaned up: $createdSleepIds", createdSleepIds.none { it in remainingSleep })
      }
    } finally {
      runBlocking {
        sentinelStepsId?.let { client.deleteRecords(StepsRecord::class, listOf(it), emptyList()) }
        sentinelHrId?.let { client.deleteRecords(HeartRateRecord::class, listOf(it), emptyList()) }
        sentinelSleepId?.let { client.deleteRecords(SleepSessionRecord::class, listOf(it), emptyList()) }
      }
    }
  }

  // ---- sensors ----

  @Test
  fun theSensorsScreenShowsGravityAndKeepsCounting() {
    ActivityScenario.launch<SensorsActivity>(view("apksim://sensors", SensorsActivity::class.java)).use { s ->
      var name = ""
      s.onActivity { a ->
        val sm = a.getSystemService(android.hardware.SensorManager::class.java)
        name = sm.getDefaultSensor(android.hardware.Sensor.TYPE_ACCELEROMETER)!!.name
        assertEquals("sensors: ${sm.getSensorList(android.hardware.Sensor.TYPE_ALL).size}", s.header(a))
      }
      s.waitForLine("default accelerometer: $name")
      val row = Regex(Regex.escape("$name (type 1, ") + ".*: (-?[\\d.]+) (-?[\\d.]+) (-?[\\d.]+), n=(\\d+)")
      fun read(): List<Double>? = s.lines().firstNotNullOfOrNull { row.matchEntire(it) }?.groupValues?.drop(1)?.map { it.toDouble() }
      waitFor({ "accelerometer values in ${s.lines()}" }) { read() != null }
      val (x, y, z, n) = read()!!
      assertEquals("|$x $y $z| is gravity", 9.81, sqrt(x * x + y * y + z * z), 0.3)
      waitFor({ "more events than $n: ${read()}" }) { read()!![3] >= n + 5 }
    }
  }

  private fun ActivityScenario<SensorsActivity>.header(a: Activity): String {
    var found = ""
    fun walk(v: View) {
      if (v is TextView && v.text.startsWith("sensors: ")) found = v.text.toString()
      if (v is ViewGroup) for (i in 0 until v.childCount) walk(v.getChildAt(i))
    }
    walk(a.window.decorView)
    return found
  }

  @Test
  fun aLightChangeReachesTheSensorsScreen() {
    apksimOnly("`apksim sensor`")
    try {
      ActivityScenario.launch<SensorsActivity>(view("apksim://sensors", SensorsActivity::class.java)).use { s ->
        for (lux in listOf("1234", "7")) {
          shell("apksim sensor light $lux")
          waitFor({ "$lux lux in ${s.lines()}" }) { s.lines().any { "(type 5, " in it && ": $lux.00, n=" in it } }
        }
      }
    } finally {
      shell("apksim sensor reset")
    }
  }

  // ---- system bars ----

  @Test
  fun hidingAndShowingTheBarsMovesTheInsetsOnScreen() {
    if (canSetSystemBars) shell("apksim bars status on nav gesture")
    val confirmed = if (canSetSystemBars) null else shell("settings get secure immersive_mode_confirmations")
    if (!canSetSystemBars) shell("settings put secure immersive_mode_confirmations confirmed")
    try {
      ActivityScenario.launch(SystemBarsActivity::class.java).use { s ->
        var shown = ""
        s.onActivity {
          val bars = it.window.decorView.rootWindowInsets.getInsetsIgnoringVisibility(WindowInsets.Type.systemBars())
          assertTrue("the device has both bars: $bars", bars.top > 0 && bars.bottom > 0)
          shown = "bars: status=${bars.top} nav=${bars.bottom}"
        }
        s.waitForLine(shown)
        for (how in listOf("Hide bars", "Immersive sticky")) {
          onView(withText(how)).perform(click())
          s.waitForLine("bars: status=0 nav=0")
          onView(withText("Show bars")).perform(click())
          s.waitForLine(shown)
        }
        onView(withText("Flag fullscreen")).perform(click())
        s.waitForLine(shown.replace(Regex("status=\\d+"), "status=0"))
      }
    } finally {
      if (canSetSystemBars) shell("apksim bars status off nav off")
      else if (confirmed == "null") shell("settings delete secure immersive_mode_confirmations")
      else shell("settings put secure immersive_mode_confirmations $confirmed")
    }
  }

  // ---- notifications ----

  private val notifications get() = context.getSystemService(NotificationManager::class.java)

  private fun posted(id: Int) = notifications.activeNotifications.firstOrNull { it.id == id }?.notification

  /** The screen posts as it is created and finishes at once. */
  private fun post(kind: String, id: Int): Notification {
    ActivityScenario.launch<NotifyActivity>(view("apksim://notify?kind=$kind", NotifyActivity::class.java)).use {
      waitFor({ "the $kind notification, the screen ${it.state}" }) { posted(id) != null && it.state == Lifecycle.State.DESTROYED }
    }
    return posted(id)!!
  }

  private fun noNotifications() {
    grant(Manifest.permission.POST_NOTIFICATIONS)
    notifications.cancelAll()
    waitFor({ "no notifications" }) { notifications.activeNotifications.isEmpty() }
  }

  @Test
  fun eachPostedNotificationHasItsContentUntilItIsCancelled() {
    noNotifications()
    fun text(n: Notification) = n.extras.run { "${getCharSequence(Notification.EXTRA_TITLE)} / ${getCharSequence(Notification.EXTRA_TEXT)}" }
    try {
      assertEquals("Trip reminder / Italian vacation starts tomorrow", text(post("plain", 10)))
      val urgent = post("urgent", 11)
      assertEquals("Gate change / Your flight now leaves from gate B12", text(urgent))
      assertEquals(NotificationManager.IMPORTANCE_HIGH, notifications.getNotificationChannel(urgent.channelId).importance)
      val progress = post("progress", 12)
      assertEquals(40, progress.extras.getInt(Notification.EXTRA_PROGRESS))
      assertEquals(100, progress.extras.getInt(Notification.EXTRA_PROGRESS_MAX))
      assertEquals(listOf("Pause", "Cancel"), progress.actions.map { it.title.toString() })
      post("ongoing", 13)
      assertEquals(listOf(false, false, false, true), (10..13).map { posted(it)!!.flags and Notification.FLAG_ONGOING_EVENT != 0 })
      assertEquals(listOf(true, true, true, false), (10..13).map { posted(it)!!.flags and Notification.FLAG_AUTO_CANCEL != 0 })
      notifications.cancel(11)
      waitFor({ "the urgent one cancelled" }) { posted(11) == null }
      assertEquals(listOf(10, 12, 13), (10..13).filter { posted(it) != null })
    } finally {
      notifications.cancelAll()
    }
  }

  // ---- time zone ----

  @Test
  fun theTimeZoneScreenFollowsEachZoneChangeOnce() {
    val original = TimeZone.getDefault().id
    fun set(zone: String) = shell(if (onApksim) "apksim timezone $zone" else "cmd alarm set-timezone $zone")
    val (first, second) = listOf("Asia/Tokyo", "America/New_York", "Europe/Paris").filter { it != original }
    try {
      ActivityScenario.launch<TimeZoneActivity>(view("apksim://timezone", TimeZoneActivity::class.java)).use { s ->
        s.waitForLine("tz changes: 0")
        s.waitForLine("jdk zone: $original")
        for ((n, zone) in listOf(first, second).withIndex()) {
          set(zone)
          s.waitForLine("tz changes: ${n + 1} to $zone")
          for (source in listOf("jdk", "icu", "joda")) s.waitForLine("$source zone: $zone")
        }
        pass(500)
        assertEquals("one broadcast a change", "tz changes: 2 to $second", s.line("tz changes: "))
      }
    } finally {
      set(original)
      waitFor({ "$original back" }) { TimeZone.getDefault().id == original }
    }
  }

  // ---- permissions and the platform version ----

  /** The permission is one no test needs denied: a grant stays for the install, as taking it back ends the process. */
  @Test
  fun aPermissionScreenShowsAGrantWhenItResumes() = board("internet", "secure settings", "exercise", "asked") { ui ->
    val exercise = "android.permission.health.READ_EXERCISE"
    assumeTrue("needs a fresh install: $exercise is granted already",
      context.checkSelfPermission(exercise) == PackageManager.PERMISSION_DENIED)
    lateinit var ask: () -> Unit
    onActivity { a ->
      fun state(p: String) = if (a.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED) "granted" else "denied"
      val launcher = a.activityResultRegistry.register("exercise", ActivityResultContracts.RequestPermission()) { ui.add("asked", "$it") }
      ask = { launcher.launch(exercise) }
      a.lifecycle.addObserver(object : DefaultLifecycleObserver {
        override fun onResume(owner: LifecycleOwner) {
          ui.set("internet", state(Manifest.permission.INTERNET))
          ui.set("secure settings", state(Manifest.permission.WRITE_SECURE_SETTINGS))
          ui.set("exercise", state(exercise))
        }
      })
    }
    assertEquals(listOf("internet: granted", "secure settings: denied", "exercise: denied", "asked: -"), lines())
    grant(exercise)
    moveToState(Lifecycle.State.STARTED)
    moveToState(Lifecycle.State.RESUMED)
    assertEquals(listOf("internet: granted", "secure settings: denied", "exercise: granted", "asked: -"), lines())
    // Asking for what is granted answers at once, with no dialog.
    onActivity { ask() }
    waitForLine("asked: true")
  }

  /** One platform: the SDK level, the property a script reads, the release name and the resources chosen for it agree. */
  @Test
  fun theApiLevelIsTheSameWhereverItIsRead() {
    val sdk = Build.VERSION.SDK_INT
    assertEquals(sdk.toString(), shell("getprop ro.build.version.sdk"))
    assertEquals("Android ${sdk - 20} is API $sdk", (sdk - 20).toString(), Build.VERSION.RELEASE)
    assertEquals(sdk, Build.VERSION.SDK_INT_FULL / 100_000)
    val test = instrumentation.context
    val id = test.resources.getIdentifier("upg_services_api_level", "string", test.packageName)
    board("resources") { ui ->
      onActivity { ui.set("resources", test.getString(id)) }
      assertEquals("the newest -vN folder not above $sdk", listOf("resources: ${minOf(sdk, 38)}"), lines())
    }
  }

  /** An app that targets 35 or later: Android 15's edge-to-edge is enforced, whatever it asks for. */
  @Suppress("DEPRECATION")
  @Test
  fun anAppOfTarget35OrLaterIsDrawnEdgeToEdge() {
    assumeTrue(context.applicationInfo.targetSdkVersion >= 35)
    if (canSetSystemBars) shell("apksim bars status on nav gesture")
    try {
      ActivityScenario.launch(ComponentActivity::class.java).use { s ->
        lateinit var content: View
        s.onActivity { a ->
          a.window.statusBarColor = Color.RED
          content = View(a)
          a.setContentView(content)
        }
        waitFor({ "a layout of the content" }) { content.isLaidOut }
        s.onActivity { a ->
          val bars = a.window.decorView.rootWindowInsets.getInsets(WindowInsets.Type.systemBars())
          assertTrue("the device shows both bars: $bars", bars.top > 0 && bars.bottom > 0)
          val at = IntArray(2).also { content.getLocationInWindow(it) }
          assertEquals("under the status bar", 0, at[1])
          assertEquals("and under the navigation bar", a.window.decorView.height, content.height)
          assertEquals("its status bar colour is not taken", Color.TRANSPARENT, a.window.statusBarColor)
        }
      }
    } finally {
      if (canSetSystemBars) shell("apksim bars status off nav off")
    }
  }

  // ---- broadcasts and work ----

  @Test
  fun anOrderedBroadcastCrossesTheScreenByPriority() = board("heard") { ui ->
    val action = "dev.apksim.upgrade.ORDERED"
    fun receiver(name: String) = object : BroadcastReceiver() {
      override fun onReceive(c: Context, i: Intent) {
        ui.add("heard", "$name($resultData)")
        resultData = name
      }
    }
    val registered = listOf("low" to -5, "high" to 10, "middle" to 3, "lowest" to -10).map { (name, priority) ->
      receiver(name).also {
        context.registerReceiver(it, IntentFilter(action).apply { this.priority = priority }, Context.RECEIVER_NOT_EXPORTED)
      }
    }
    try {
      context.sendOrderedBroadcast(Intent(action).setPackage(context.packageName), null, receiver("last"), main, 0, "start", null)
      waitForLine("heard: high(start) middle(high) low(middle) lowest(low) last(lowest)")
    } finally {
      registered.forEach { context.unregisterReceiver(it) }
    }
  }

  /** A counter that registers in onStart and unregisters in onStop, as a screen does. */
  @Test
  fun aScreenHearsBroadcastsOnlyWhileItIsStarted() = board("count") { ui ->
    val action = "dev.apksim.upgrade.COUNT"
    fun send(n: Int) {
      val done = AtomicInteger()
      val end = object : BroadcastReceiver() { override fun onReceive(c: Context, i: Intent) { done.incrementAndGet() } }
      context.sendOrderedBroadcast(Intent(action).setPackage(context.packageName).putExtra("n", n), null, end, main, 0, null, null)
      waitFor({ "broadcast $n to finish" }) { done.get() == 1 }
    }
    onActivity { a ->
      a.lifecycle.addObserver(object : DefaultLifecycleObserver {
        val receiver = object : BroadcastReceiver() {
          override fun onReceive(c: Context, i: Intent) = ui.add("count", "${i.getIntExtra("n", -1)}")
        }
        override fun onStart(owner: LifecycleOwner) { a.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED) }
        override fun onStop(owner: LifecycleOwner) = a.unregisterReceiver(receiver)
      })
    }
    send(1)
    moveToState(Lifecycle.State.CREATED)
    send(2)
    moveToState(Lifecycle.State.RESUMED)
    send(3)
    assertEquals(listOf("count: 1 3"), lines())
  }

  class Adds(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
      runs.incrementAndGet()
      return Result.success(workDataOf("sum" to inputData.getInt("sum", 0) + inputData.getInt("add", 0), "add" to 2))
    }
  }

  @Test
  fun aWorkChainsResultReachesTheScreenOnce() = board("work", "ends") { ui ->
    runs.set(0)
    val wm = WorkManager.getInstance(context)
    val first = OneTimeWorkRequestBuilder<Adds>().setInputData(workDataOf("sum" to 40, "add" to 0)).build()
    val second = OneTimeWorkRequestBuilder<Adds>().build()
    onActivity { a ->
      wm.getWorkInfoByIdLiveData(second.id).observe(a) { info ->
        if (info == null) return@observe
        ui.set("work", if (info.state == WorkInfo.State.SUCCEEDED) "sum ${info.outputData.getInt("sum", -1)}" else "${info.state}")
        if (info.state.isFinished) ui.add("ends", info.state.name)
      }
    }
    try {
      wm.beginUniqueWork("upgrade-services", ExistingWorkPolicy.REPLACE, first).then(second).enqueue()
      waitForLine("work: sum 42", 40)
      pass(300)
      assertEquals(listOf("work: sum 42", "ends: SUCCEEDED"), lines())
      assertEquals("each worker ran once", 2, runs.get())
    } finally {
      wm.cancelUniqueWork("upgrade-services")
    }
  }

  private companion object {
    val runs = AtomicInteger()
  }
}
