package dev.apksim.composeapp

import android.Manifest
import android.bluetooth.BluetoothA2dp
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothHeadset
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRouter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.IOException
import java.util.UUID
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Headphones and serial Bluetooth devices as an app sees them (apksim's ClassicBluetooth and Rfcomm): `bluetooth connect`
 * and `disconnect`, the broadcasts and their order, the profile proxies, AudioManager's outputs, MediaRouter's route and
 * RFCOMM sockets. The devices are apksim's, so there is nothing here for an emulator to run.
 */
@RunWith(AndroidJUnit4::class)
class ClassicBluetoothTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val adapter get() = context.getSystemService(BluetoothManager::class.java).adapter
  private val audio get() = context.getSystemService(AudioManager::class.java)
  private val buds = "00:11:22:33:44:55"
  private val serial = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")

  /** `--engine art`. */
  private val art = Build.FINGERPRINT.startsWith("apksim/standalone/")

  private fun bluetooth(command: String) = shell("apksim bluetooth $command")

  private fun shell(command: String): String {
    try {
      val pfd = instrumentation.uiAutomation.executeShellCommand(command)
      return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }.trim()
    } catch (e: IOException) {
      if (!art) throw e
      return e.message!!  // how that engine's shell answers a command that failed
    }
  }

  private fun waitFor(what: String, done: () -> Boolean) {
    val deadline = System.currentTimeMillis() + 10_000
    while (!done()) {
      assertTrue("timed out waiting for $what", System.currentTimeMillis() < deadline)
      instrumentation.waitForIdleSync()
      Thread.sleep(20)
    }
  }

  @Before
  fun setUp() {
    assumeTrue((Build.FINGERPRINT == "robolectric" || art) && Build.VERSION.SDK_INT >= 31)
    instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.BLUETOOTH_CONNECT)
    // Whatever the test before left connected (nothingIsPairedAtATestsStart does).
    assertEquals("0 devices", bluetooth("devices"))
    assertFalse(selectedRoute() == "Left")
  }

  private fun selectedRoute(): String {
    var name = ""
    instrumentation.runOnMainSync {
      name = context.getSystemService(MediaRouter::class.java).getSelectedRoute(MediaRouter.ROUTE_TYPE_LIVE_AUDIO).name.toString()
    }
    return name
  }

  private fun broadcasts(vararg actions: String): Pair<MutableList<String>, BroadcastReceiver> {
    val seen = mutableListOf<String>()
    val receiver =
      object : BroadcastReceiver() {
        override fun onReceive(c: Context, intent: Intent) {
          val state =
            intent.getIntExtra(BluetoothProfile.EXTRA_STATE, intent.getIntExtra(BluetoothAdapter.EXTRA_CONNECTION_STATE, -1))
          seen += intent.action!!.substringAfter("android.").substringBefore(".action").substringAfter("bluetooth.") +
            "." + intent.action!!.substringAfterLast('.') + if (state < 0) "" else "=$state"
          if (intent.action != AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
            assertEquals(buds, intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)!!.address)
          }
        }
      }
    context.registerReceiver(receiver, IntentFilter().apply { actions.forEach(::addAction) }, Context.RECEIVER_EXPORTED)
    return seen to receiver
  }

  private fun proxy(profile: Int): BluetoothProfile {
    val got = AtomicReference<BluetoothProfile>()
    val listener =
      object : BluetoothProfile.ServiceListener {
        override fun onServiceConnected(p: Int, proxy: BluetoothProfile) = got.set(proxy)

        override fun onServiceDisconnected(p: Int) {}
      }
    assertTrue(adapter.getProfileProxy(context, listener, profile))
    waitFor("the profile's proxy") { got.get() != null }
    return got.get()
  }

  /** Hidden in the SDK. */
  private fun batteryLevel(device: BluetoothDevice) = BluetoothDevice::class.java.getMethod("getBatteryLevel").invoke(device)

  @Test
  fun headphonesConnectAndDisconnectWithADevicesBroadcasts() {
    val (seen, receiver) =
      broadcasts(
        BluetoothDevice.ACTION_ACL_CONNECTED,
        BluetoothDevice.ACTION_ACL_DISCONNECTED,
        BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED,
        BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED,
        BluetoothAdapter.ACTION_CONNECTION_STATE_CHANGED,
        AudioManager.ACTION_AUDIO_BECOMING_NOISY,
      )
    try {
      val a2dp = proxy(BluetoothProfile.A2DP)
      val headset = proxy(BluetoothProfile.HEADSET)
      assertEquals(emptyList<BluetoothDevice>(), a2dp.connectedDevices)
      assertEquals(BluetoothProfile.STATE_DISCONNECTED, adapter.getProfileConnectionState(BluetoothProfile.A2DP))

      assertEquals("ok (connected)", bluetooth("connect $buds battery=70 name=Swim Buds Pro"))
      waitFor("the connection") { seen.lastOrNull() == "adapter.CONNECTION_STATE_CHANGED=2" }
      assertEquals(
        listOf(
          "device.ACL_CONNECTED",
          "adapter.CONNECTION_STATE_CHANGED=1",
          "a2dp.profile.CONNECTION_STATE_CHANGED=1",
          "a2dp.profile.CONNECTION_STATE_CHANGED=2",
          "headset.profile.CONNECTION_STATE_CHANGED=1",
          "headset.profile.CONNECTION_STATE_CHANGED=2",
          "adapter.CONNECTION_STATE_CHANGED=2",
        ),
        seen,
      )
      val device = adapter.bondedDevices.single()
      assertEquals(buds, device.address)
      assertEquals("Swim Buds Pro", device.name)
      assertEquals(BluetoothDevice.BOND_BONDED, device.bondState)
      assertEquals(BluetoothDevice.DEVICE_TYPE_CLASSIC, device.type)
      assertEquals(70, batteryLevel(device))
      assertEquals(0x418, device.bluetoothClass.deviceClass)
      assertTrue(device.bluetoothClass.hasService(BluetoothClass.Service.AUDIO))
      assertEquals(listOf("110b", "110e", "111e"), device.uuids.map { it.toString().substring(4, 8) })
      assertEquals(listOf(device), a2dp.connectedDevices)
      assertEquals(listOf(device), headset.getDevicesMatchingConnectionStates(intArrayOf(BluetoothProfile.STATE_CONNECTED)))
      assertEquals(BluetoothProfile.STATE_CONNECTED, a2dp.getConnectionState(device))
      assertEquals(BluetoothProfile.STATE_CONNECTED, adapter.getProfileConnectionState(BluetoothProfile.HEADSET))

      seen.clear()
      assertEquals("ok (disconnected)", bluetooth("disconnect $buds"))
      waitFor("the end of the link") { seen.lastOrNull() == "device.ACL_DISCONNECTED" }
      assertEquals("AUDIO_BECOMING_NOISY", seen.first().substringAfterLast('.'))
      assertEquals(
        listOf("a2dp.profile.CONNECTION_STATE_CHANGED=3", "a2dp.profile.CONNECTION_STATE_CHANGED=0"),
        seen.filter { it.startsWith("a2dp") },
      )
      assertEquals("adapter.CONNECTION_STATE_CHANGED=0", seen[seen.size - 2])
      assertEquals(emptyList<BluetoothDevice>(), a2dp.connectedDevices)
      assertEquals("still paired", setOf(device), adapter.bondedDevices)
      assertEquals("unknown", -1, batteryLevel(device))
    } finally {
      context.unregisterReceiver(receiver)
    }
  }

  @Test
  fun mediaPlaysOnTheHeadphonesWhileTheyAreConnected() {
    val events = mutableListOf<String>()
    val callback =
      object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<AudioDeviceInfo>) {
          events += added.filter { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP }.map { "+${it.productName}" }
        }

        override fun onAudioDevicesRemoved(removed: Array<AudioDeviceInfo>) {
          events += removed.filter { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP }.map { "-${it.productName}" }
        }
      }
    val routeEvents = mutableListOf<String>()
    val routeCallback =
      object : MediaRouter.SimpleCallback() {
        override fun onRouteAdded(router: MediaRouter, info: MediaRouter.RouteInfo) {
          assertEquals(Looper.getMainLooper(), Looper.myLooper())
          routeEvents += "+${info.name}"
        }

        override fun onRouteSelected(router: MediaRouter, type: Int, info: MediaRouter.RouteInfo) {
          assertEquals(Looper.getMainLooper(), Looper.myLooper())
          routeEvents += ">${info.name}"
        }

        override fun onRouteRemoved(router: MediaRouter, info: MediaRouter.RouteInfo) {
          assertEquals(Looper.getMainLooper(), Looper.myLooper())
          routeEvents += "-${info.name}"
        }
      }
    instrumentation.runOnMainSync {
      context.getSystemService(MediaRouter::class.java).addCallback(MediaRouter.ROUTE_TYPE_LIVE_AUDIO, routeCallback)
    }
    val media = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build()
    val types = { audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type } }
    val before = types()
    // Another context's AudioManager than the one asked below.
    val other = context.createAttributionContext(null).getSystemService(AudioManager::class.java)
    other.registerAudioDeviceCallback(callback, Handler(Looper.getMainLooper()))
    try {
      bluetooth("connect $buds name=Buds")
      waitFor("the callback") { events == listOf("+Buds") }
      assertEquals(before + listOf(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO), types())
      if (Build.VERSION.SDK_INT >= 33) {
        assertEquals("Buds", audio.getAudioDevicesForAttributes(media).single().productName.toString())
      }
      @Suppress("DEPRECATION") assertTrue(audio.isBluetoothA2dpOn)
      assertTrue(audio.availableCommunicationDevices.any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO })
      assertFalse(audio.availableCommunicationDevices.any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP })
      val sco = audio.availableCommunicationDevices.first { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }
      assertTrue(audio.setCommunicationDevice(sco))
      @Suppress("DEPRECATION") audio.isSpeakerphoneOn = false // ends a choice of the speaker only
      assertEquals("Buds", audio.communicationDevice?.productName.toString())
      assertEquals("Buds", selectedRoute())
      assertTrue("$routeEvents", routeEvents.containsAll(listOf("+Buds", ">Buds")))

      bluetooth("off")
      waitFor("the callback") { events == listOf("+Buds", "-Buds") }
      assertEquals(before, types())
      assertFalse(audio.communicationDevice?.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO)
      assertFalse(selectedRoute() == "Buds")
      assertTrue("$routeEvents", routeEvents.contains("-Buds"))
      assertTrue(bluetooth("connect $buds").contains("Bluetooth is off"))
    } finally {
      bluetooth("on")
      other.unregisterAudioDeviceCallback(callback)
      instrumentation.runOnMainSync {
        context.getSystemService(MediaRouter::class.java).removeCallback(routeCallback)
      }
    }
  }

  @Test
  fun aSerialSocketCarriesBytesBothWays() {
    val device = adapter.getRemoteDevice(buds)
    assertThrows(IOException::class.java) { device.createRfcommSocketToServiceRecord(serial).connect() }
    bluetooth("connect $buds profiles=none uuids=1101 name=Scale")
    assertThrows("a service it has not", IOException::class.java) {
      device.createRfcommSocketToServiceRecord(UUID.randomUUID()).connect()
    }
    val socket = device.createInsecureRfcommSocketToServiceRecord(serial)
    assertFalse(socket.isConnected)
    socket.connect()
    assertTrue(socket.isConnected)
    assertEquals(device, socket.remoteDevice)
    socket.outputStream.write(byteArrayOf(1, 2, 3))

    val id = bluetooth("rfcomm").substringAfter("; ").substringBefore(' ')
    assertEquals("ok (socket $id)", bluetooth("rfcomm send $buds a0ff"))
    bluetooth("rfcomm send $buds#$id 07")
    assertEquals(3, socket.inputStream.available())
    val got = ByteArray(8)
    assertEquals(2, socket.inputStream.read(got))
    assertArrayEquals(byteArrayOf(0xa0.toByte(), 0xff.toByte()), got.copyOf(2))
    assertEquals(7, socket.inputStream.read())

    // A read that waits ends with the link, as a device's does.
    val failure = AtomicReference<Exception>()
    val reader = Thread { try { socket.inputStream.read() } catch (e: Exception) { failure.set(e) } }
    reader.start()
    Thread.sleep(50)
    bluetooth("disconnect $buds")
    reader.join(5000)
    assertTrue("${failure.get()}", failure.get() is IOException)
    assertThrows(IOException::class.java) { socket.outputStream.write(1) }
    socket.close()
    assertFalse(socket.isConnected)
    assertThrows(IOException::class.java) { socket.connect() }
    assertEquals("0 sockets", bluetooth("rfcomm"))

    // It connects again as what it was, a scale, and the reflection fallback of serial apps reaches its serial port.
    bluetooth("connect $buds")
    assertTrue(bluetooth("devices").contains("\"Scale\" connected (no profile)"))
    val byChannel = BluetoothDevice::class.java.getMethod("createRfcommSocket", Int::class.java).invoke(device, 1) as BluetoothSocket
    byChannel.connect()
    assertTrue(bluetooth("rfcomm").contains("$buds $serial"))
    byChannel.close()
  }

  @Test
  fun aManifestReceiverHearsOfAConnection() {
    HeadphonesReceiver.seen.clear()
    bluetooth("connect $buds name=Buds")
    waitFor("the manifest's receiver") { HeadphonesReceiver.seen.contains("ACL_CONNECTED $buds") }
  }

  @Test
  fun theServicesOfTheProfilesFollowTheAdapter() {
    val heard = mutableListOf<String>()
    fun listener(name: String) =
      object : BluetoothProfile.ServiceListener {
        override fun onServiceConnected(p: Int, proxy: BluetoothProfile) {
          heard += "$name on"
          if (name == "closed") adapter.closeProfileProxy(p, proxy)
        }

        override fun onServiceDisconnected(p: Int) {
          heard += "$name off"
        }
      }
    adapter.getProfileProxy(context, listener("kept"), BluetoothProfile.A2DP)
    adapter.getProfileProxy(context, listener("closed"), BluetoothProfile.HEADSET)
    waitFor("both proxies") { heard.size == 2 }
    try {
      bluetooth("off")
      adapter.getProfileProxy(context, listener("late"), BluetoothProfile.HEADSET)
      waitFor("the end") { heard.size == 3 }
    } finally {
      bluetooth("on")
    }
    waitFor("the next start") { heard.size == 5 }
    assertEquals(listOf("kept on", "closed on", "kept off", "kept on", "late on"), heard)
  }

  @Test
  fun aDeviceSaysNothingWithoutBluetoothConnect() {
    assumeTrue(context.applicationInfo.targetSdkVersion >= 31)
    bluetooth("connect $buds name=Buds")
    val device = adapter.getRemoteDevice(buds)
    assertEquals("Buds", device.name)
    shell("pm revoke ${context.packageName} ${Manifest.permission.BLUETOOTH_CONNECT}")
    assertThrows(SecurityException::class.java) { device.name }
    assertThrows(SecurityException::class.java) { device.bluetoothClass }
    assertThrows(SecurityException::class.java) { device.uuids }
    assertThrows(SecurityException::class.java) { device.createRfcommSocketToServiceRecord(serial).connect() }
  }

  /** An app that targets Android 11 or older has BLUETOOTH, and does not know of BLUETOOTH_CONNECT. */
  @Test
  fun anOlderTargetReadsADeviceWithoutBluetoothConnect() {
    assumeTrue(context.applicationInfo.targetSdkVersion < 31)
    shell("pm revoke ${context.packageName} ${Manifest.permission.BLUETOOTH_CONNECT}")
    bluetooth("connect $buds uuids=1101 name=Buds")
    val device = adapter.bondedDevices.single()
    assertEquals("Buds", device.name)
    assertEquals(BluetoothDevice.BOND_BONDED, device.bondState)
    assertTrue(device.uuids.any { it.uuid == serial })
    assertEquals(BluetoothClass.Device.Major.AUDIO_VIDEO, device.bluetoothClass.majorDeviceClass)
    device.createRfcommSocketToServiceRecord(serial).use { it.connect() }
  }

  @Test
  fun aPairedDeviceIsNotPairedAgain() {
    val (seen, receiver) = broadcasts(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
    try {
      bluetooth("pair $buds")
      waitFor("the pairing") { seen.size == 2 }
      assertFalse(adapter.getRemoteDevice(buds).createBond())
      Thread.sleep(300)  // an attempt would have ended by now
      instrumentation.waitForIdleSync()
      assertEquals(2, seen.size)
      assertEquals(BluetoothDevice.BOND_BONDED, adapter.getRemoteDevice(buds).bondState)
    } finally {
      context.unregisterReceiver(receiver)
    }
  }

  @Test
  fun nothingIsPairedAtATestsStart() {
    assertTrue(adapter.bondedDevices.isEmpty())
    assertEquals("ok (paired)", bluetooth("pair $buds uuids=1101"))
    assertTrue(bluetooth("battery $buds 50").contains("not connected"))
    assertEquals(BluetoothProfile.STATE_DISCONNECTED, adapter.getProfileConnectionState(BluetoothProfile.A2DP))
    bluetooth("connect $buds")
    assertTrue(bluetooth("devices").startsWith("1 device; $buds"))
    assertEquals("ok (forgotten)", bluetooth("forget $buds"))
    assertTrue(adapter.bondedDevices.isEmpty())
    assertEquals(BluetoothDevice.BOND_NONE, adapter.getRemoteDevice(buds).bondState)
    bluetooth("connect $buds name=Left")  // for the next test's setUp
    assertEquals("Left", selectedRoute())
  }
}
