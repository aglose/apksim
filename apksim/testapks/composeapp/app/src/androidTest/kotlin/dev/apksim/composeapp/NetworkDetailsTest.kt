package dev.apksim.composeapp

import android.Manifest
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.wifi.ScanResult
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.net.Inet4Address
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters

/**
 * The network's details (HostNetworks, NetInfos, SimWifi) as the device's state changes: Wi-Fi off, mobile data,
 * `network 3g`, the location permission. apksim only: the commands are apksim's. With the default radios (RadiosTest).
 */
@Suppress("DEPRECATION")
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class NetworkDetailsTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context: Context = instrumentation.targetContext
  private val cm = context.getSystemService(ConnectivityManager::class.java)
  private val wm = context.getSystemService(WifiManager::class.java)

  private val onApksim = Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/")

  @Before
  fun onApksim() {
    assumeTrue("apksim's network commands", onApksim)
    assumeTrue("launched with the default radios", InstrumentationRegistry.getArguments().getString("radios") != "launch")
  }

  @After
  fun online() {
    if (onApksim) shell("apksim network online")
  }

  private fun shell(command: String): String {
    val pfd = instrumentation.uiAutomation.executeShellCommand(command)
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString() }
  }

  private fun address(i: Int) = listOf(0, 8, 16, 24).joinToString(".") { (i shr it and 255).toString() }

  private fun down() = cm.getNetworkCapabilities(cm.activeNetwork)!!.linkDownstreamBandwidthKbps

  /** The lease says what the network's LinkProperties say, and goes with the network. */
  @Test
  fun a_theLeaseIsTheWifiNetworks() {
    val link = cm.getLinkProperties(cm.activeNetwork)!!
    val lease = wm.dhcpInfo
    // scripts/ci-tests.sh: the interface that is the app's network, then the others it is shown
    InstrumentationRegistry.getArguments().getString("link")?.split(",")?.let { names ->
      assertEquals(names.first(), link.interfaceName)
      assertEquals(names.toSet(), cm.allNetworks.mapNotNull { cm.getLinkProperties(it)?.interfaceName }.toSet())
    }
    assertTrue(link.linkAddresses.any { it.address is Inet4Address && it.address.hostAddress == address(lease.ipAddress) })
    assertEquals(link.dhcpServerAddress!!.hostAddress, address(lease.serverAddress))
    assertEquals(link.dnsServers.first().hostAddress, address(lease.dns1))
    val default = link.routes.single { it.isDefaultRoute }
    assertEquals(default.gateway!!.hostAddress, address(lease.gateway))
    assertEquals(link.interfaceName, default.`interface`)
    assertTrue("a way to the router: ${link.routes}", link.routes.any { !it.isDefaultRoute && it.matches(default.gateway) })
    shell("apksim network wifi off")
    assertEquals(0, wm.dhcpInfo.ipAddress)
    assertEquals(0, wm.dhcpInfo.gateway)
  }

  /** The bandwidth estimate is the rate the network's conditions leave, and callbacks hear it change. */
  @Test
  fun b_bandwidthFollowsTheConditions() {
    val usual = down()
    val heard = mutableListOf<Int>()
    val cb = object : ConnectivityManager.NetworkCallback() {
      override fun onCapabilitiesChanged(network: Network, c: NetworkCapabilities) { heard += c.linkDownstreamBandwidthKbps }
    }
    cm.registerDefaultNetworkCallback(cb, Handler(Looper.getMainLooper()))
    try {
      instrumentation.waitForIdleSync()
      shell("apksim network 3g")
      instrumentation.waitForIdleSync()
      assertEquals(750, down())
      assertEquals(250, cm.getNetworkCapabilities(cm.activeNetwork)!!.linkUpstreamBandwidthKbps)
      shell("apksim network latency 10")
      shell("apksim network online")
      instrumentation.waitForIdleSync()
      assertEquals(usual, down())
      assertEquals(listOf(usual, 750, usual), heard)
    } finally {
      cm.unregisterNetworkCallback(cb)
    }
    shell("apksim network offline")
    assertNull(cm.activeNetwork)
    shell("apksim network bandwidth 500")
    assertEquals(500, down())
    // Both at once, in either order; a wrong one changes nothing.
    assertTrue(shell("apksim network latency 10 bandwidth 300").contains("rtt 10 ms, 300/300 kbps"))
    assertEquals(300, down())
    shell("apksim network latency 10 bandwidth")
    assertEquals(300, down())
  }

  /** Mobile data: its names, an estimate of its own, and no DHCP server. */
  @Test
  fun c_mobileDataHasItsOwnDetails() {
    assertEquals("WIFI", cm.activeNetworkInfo!!.typeName)
    shell("apksim network cellular on")
    shell("apksim network wifi off")
    val info = cm.activeNetworkInfo!!
    assertEquals("MOBILE" to "LTE", info.typeName to info.subtypeName)
    assertNull(cm.getLinkProperties(cm.activeNetwork)!!.dhcpServerAddress)
    assertTrue(cm.getLinkProperties(cm.activeNetwork)!!.dnsServers.isNotEmpty())
    shell("apksim network bandwidth 400")
    assertEquals(400, down())
  }

  /** A scan finds the access point the device is connected to, once the app may see it; a test's results win. */
  @Test
  fun d_scanResultsNeedLocationAndWifi() {
    assumeTrue("location not granted at launch",
      context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != android.content.pm.PackageManager.PERMISSION_GRANTED)
    assertEquals(emptyList<ScanResult>(), wm.scanResults)
    shell("pm grant ${context.packageName} ${Manifest.permission.ACCESS_FINE_LOCATION}")
    try {
      val ap = wm.scanResults.single()
      val connected = wm.connectionInfo
      assertEquals(connected.bssid, ap.BSSID)
      assertEquals(connected.ssid, "\"${ap.SSID}\"")
      assertEquals(connected.frequency, ap.frequency)
      shell("apksim network wifi signal -70")
      assertEquals(-70, wm.scanResults.single().level)
      shell("apksim network wifi off")
      assertEquals(emptyList<ScanResult>(), wm.scanResults)
      shell("apksim network wifi on")
      assertEquals(1, wm.scanResults.size)
    } finally {
      shell("pm revoke ${context.packageName} ${Manifest.permission.ACCESS_FINE_LOCATION}")
    }
    assertEquals(emptyList<ScanResult>(), wm.scanResults)
    if (Build.FINGERPRINT == "robolectric") {
      val shadow = Class.forName("org.robolectric.shadow.api.Shadow").getMethod("extract", Any::class.java).invoke(null, wm)!!
      val mine = listOf(ScanResult().apply { BSSID = "02:00:00:00:00:07" })
      shadow.javaClass.getMethod("setScanResults", List::class.java).invoke(shadow, mine)
      try {
        assertEquals(mine, wm.scanResults)
      } finally {
        shadow.javaClass.getMethod("setScanResults", List::class.java).invoke(shadow, null)
      }
    }
  }
}
