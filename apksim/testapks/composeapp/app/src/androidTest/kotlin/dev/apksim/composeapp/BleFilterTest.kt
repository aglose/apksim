package dev.apksim.composeapp

import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanSettings
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.ParcelUuid
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class BleFilterTest : BleScanFixture() {
  @Test
  @Suppress("MissingPermission")
  fun scriptedAdvertisementsMatchMaskedServiceAndManufacturerData() {
    assumeTrue("scripted BLE peripherals require apksim",
      Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))
    grantScanPermissions()
    val uuid = "ae401234-c923-4a0e-820f-45783fd460e1"
    val service = ParcelUuid.fromString(uuid)
    val addr = "C0:FF:EE:00:00:"
    val addresses = listOf("81", "82", "83", "84").map { addr + it }
    fun packet(id: String, advertised: String, manufacturer: String, data: String) =
      """{"address":"$addr$id","advertisement":{"serviceUuids":["$advertised"],
         "manufacturerData":{"0x1234":"$manufacturer"},"serviceData":{"$uuid":"$data"}}}"""

    // Each of the first three packets misses just one condition. The last matches even
    // though both masked bytes differ and both payloads extend past the filter prefix.
    val file = java.io.File(context.cacheDir, "filter-peripherals.json")
    file.writeText(listOf(
      packet("81", "180F", "AB1255", "3C5677"),
      packet("82", uuid, "BB1255", "3C5677"),
      packet("83", uuid, "AB1255", "3D5677"),
      packet("84", uuid, "AB1255", "3C5677")
    ).joinToString(prefix = "[", postfix = "]"))
    val descriptor = instrumentation.uiAutomation.executeShellCommand("apksim ble add ${file.absolutePath}")
    val output = ParcelFileDescriptor.AutoCloseInputStream(descriptor).use { it.readBytes().decodeToString() }
    val filter = ScanFilter.Builder().setServiceUuid(service)
      .setManufacturerData(0x1234, byteArrayOf(0xA0.toByte(), 0x12), byteArrayOf(0xF0.toByte(), -1))
      .setServiceData(service, byteArrayOf(0x0C, 0x56), byteArrayOf(0x0F, -1)).build()
    val all = Scan()
    val matched = Scan()
    scanner.startScan(all)
    try {
      scanner.startScan(listOf(filter), ScanSettings.Builder().build(), matched)
      try {
        waitFor("all four advertisements and the masked match ($output)", 50) {
          all.failed != 0 || matched.failed != 0 ||
            (all.results.map { it.second.device.address }.toSet().containsAll(addresses) && matched.results.isNotEmpty())
        }
      } finally {
        scanner.stopScan(matched)
      }
    } finally {
      scanner.stopScan(all)
      file.delete()
    }
    assertEquals(0, all.failed)
    assertEquals(0, matched.failed)
    val seen = all.results.associate { it.second.device.address to it.second }
    for (address in addresses) {
      assertTrue("missing packet $address", seen.containsKey(address))
      assertEquals("ScanFilter.matches for packet $address", address == addr + "84", filter.matches(seen.getValue(address)))
    }
    assertEquals(setOf(addr + "84"), matched.results.map { it.second.device.address }.toSet())
    val record = matched.results.first().second.scanRecord!!
    assertEquals(listOf(service), record.serviceUuids)
    assertArrayEquals(byteArrayOf(0xAB.toByte(), 0x12, 0x55), record.getManufacturerSpecificData(0x1234))
    assertArrayEquals(byteArrayOf(0x3C, 0x56, 0x77), record.getServiceData(service))
  }
}
