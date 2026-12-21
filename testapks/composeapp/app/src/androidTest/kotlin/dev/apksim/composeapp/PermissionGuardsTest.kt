package dev.apksim.composeapp

import android.Manifest
import android.app.admin.DevicePolicyManager
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.provider.E2eeContactKeysManager
import android.security.advancedprotection.AdvancedProtectionManager
import android.telecom.TelecomManager
import android.telephony.CarrierConfigManager
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Calls a device guards with a permission throw [SecurityException] here too when the app does not hold it, succeed
 * once it is granted, and throw again after a revoke (issue 955). Runtime permissions start denied; the normal ones
 * this class grants are not in the test app's manifest, so they start denied as well.
 */
@RunWith(AndroidJUnit4::class)
class PermissionGuardsTest {
  private val instrumentation = InstrumentationRegistry.getInstrumentation()
  private val context = instrumentation.targetContext
  private val ui = instrumentation.uiAutomation

  private fun grant(permission: String) {
    ui.grantRuntimePermission(context.packageName, permission)
    assertEquals(permission, PackageManager.PERMISSION_GRANTED, context.checkSelfPermission(permission))
  }

  private fun revoke(permission: String) {
    ui.revokeRuntimePermission(context.packageName, permission)
    assertEquals(permission, PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
  }

  private fun denied(block: () -> Unit) {
    assertThrows(SecurityException::class.java, block)
  }

  @Test
  fun telephonyAnswersFollowReadPhoneState() {
    val tm = context.getSystemService(TelephonyManager::class.java)
    denied { tm.callState }
    grant(Manifest.permission.READ_PHONE_STATE)
    tm.callState
    assertNotNull(tm.serviceState)
    revoke(Manifest.permission.READ_PHONE_STATE)
    denied { tm.callState }
    denied { tm.serviceState }
  }

  @Test
  fun line1NumberFollowsReadPhoneNumbers() {
    val tm = context.getSystemService(TelephonyManager::class.java)
    denied { tm.line1Number }
    grant(Manifest.permission.READ_PHONE_NUMBERS)
    tm.line1Number  // null with no SIM, but not a SecurityException
    revoke(Manifest.permission.READ_PHONE_NUMBERS)
    denied { tm.line1Number }
  }

  @Test
  fun telecomAndSubscriptionsFollowReadPhoneState() {
    val telecom = context.getSystemService(TelecomManager::class.java)
    val subscriptions = context.getSystemService(SubscriptionManager::class.java)
    val carrier = context.getSystemService(CarrierConfigManager::class.java)
    denied { telecom.isInCall }
    denied { subscriptions.activeSubscriptionInfoCount }
    denied { carrier.getConfigForSubId(SubscriptionManager.DEFAULT_SUBSCRIPTION_ID) }
    grant(Manifest.permission.READ_PHONE_STATE)
    telecom.isInCall
    subscriptions.activeSubscriptionInfoCount
    carrier.getConfigForSubId(SubscriptionManager.DEFAULT_SUBSCRIPTION_ID)
    revoke(Manifest.permission.READ_PHONE_STATE)
    denied { telecom.isInCall }
    denied { subscriptions.activeSubscriptionInfoCount }
  }

  @Test
  fun ownSelfManagedPhoneAccountsNeedManageOwnCalls() {
    val telecom = context.getSystemService(TelecomManager::class.java)
    denied { telecom.ownSelfManagedPhoneAccounts }
    grant(Manifest.permission.MANAGE_OWN_CALLS)
    assertTrue(telecom.ownSelfManagedPhoneAccounts.isEmpty())
    revoke(Manifest.permission.MANAGE_OWN_CALLS)
    denied { telecom.ownSelfManagedPhoneAccounts }
  }

  @Test
  fun bluetoothAdapterGettersNeedConnectOrScan() {
    assumeTrue(context.applicationInfo.targetSdkVersion >= 31)
    val adapter = context.getSystemService(BluetoothManager::class.java).adapter
    denied { adapter.name }
    denied { adapter.bondedDevices }
    @Suppress("DEPRECATION")
    denied { adapter.scanMode }
    denied { adapter.isDiscovering }
    grant(Manifest.permission.BLUETOOTH_CONNECT)
    assertNotNull(adapter.name)
    adapter.bondedDevices
    @Suppress("DEPRECATION")
    denied { adapter.scanMode }
    grant(Manifest.permission.BLUETOOTH_SCAN)
    @Suppress("DEPRECATION")
    adapter.scanMode
    adapter.isDiscovering
    revoke(Manifest.permission.BLUETOOTH_CONNECT)
    denied { adapter.name }
    denied { adapter.bondedDevices }
    revoke(Manifest.permission.BLUETOOTH_SCAN)
    @Suppress("DEPRECATION")
    denied { adapter.scanMode }
    denied { adapter.isDiscovering }
    // isEnabled needs no permission, as on a device.
    adapter.isEnabled
    assertEquals(BluetoothAdapter.STATE_ON, adapter.state)
  }

  @Test
  fun biometricCanAuthenticateNeedsUseBiometric() {
    val biometric = context.getSystemService(BiometricManager::class.java)
    denied { biometric.canAuthenticate() }
    grant(Manifest.permission.USE_BIOMETRIC)
    biometric.canAuthenticate()
    revoke(Manifest.permission.USE_BIOMETRIC)
    denied { biometric.canAuthenticate() }
  }

  @Test
  fun passwordComplexityNeedsItsPermission() {
    val dpm = context.getSystemService(DevicePolicyManager::class.java)
    denied { dpm.passwordComplexity }
    grant(Manifest.permission.REQUEST_PASSWORD_COMPLEXITY)
    dpm.passwordComplexity
    revoke(Manifest.permission.REQUEST_PASSWORD_COMPLEXITY)
    denied { dpm.passwordComplexity }
  }

  @Test
  fun contactKeysNeedReadContacts() {
    val keys = context.getSystemService(E2eeContactKeysManager::class.java)
    denied { keys.allE2eeSelfKeys }
    grant(Manifest.permission.READ_CONTACTS)
    keys.allE2eeSelfKeys
    revoke(Manifest.permission.READ_CONTACTS)
    denied { keys.allE2eeSelfKeys }
  }

  @Test
  fun advancedProtectionNeedsItsPermission() {
    val manager = context.getSystemService(AdvancedProtectionManager::class.java)
    denied { manager.isAdvancedProtectionEnabled }
    grant(Manifest.permission.QUERY_ADVANCED_PROTECTION_MODE)
    manager.isAdvancedProtectionEnabled
    revoke(Manifest.permission.QUERY_ADVANCED_PROTECTION_MODE)
    denied { manager.isAdvancedProtectionEnabled }
  }
}
