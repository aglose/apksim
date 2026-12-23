package dev.apksim.composeapp

import android.Manifest
import android.app.admin.DevicePolicyManager
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.provider.E2eeContactKeysManager
import android.security.advancedprotection.AdvancedProtectionManager
import android.net.Uri
import android.os.Bundle
import android.telecom.PhoneAccount
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager
import android.telephony.CarrierConfigManager
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import android.content.ComponentName
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Calls a device guards with a permission throw [SecurityException] here too when the app does not hold it, succeed
 * once it is granted, and throw again after a revoke (issue 955). Runtime permissions start denied; the normal ones
 * this class grants are not in the test app's manifest, so they start denied as well, except USE_BIOMETRIC, which the
 * app declares for Settings → Unlock and which this class revokes before the denied assertion.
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
    if (context.applicationInfo.targetSdkVersion >= 31) {
      @Suppress("DEPRECATION")
      denied { tm.callState }
      denied { tm.callStateForSubscription }
    }
    denied { tm.serviceState }
    grant(Manifest.permission.READ_PHONE_STATE)
    @Suppress("DEPRECATION")
    tm.callState
    tm.callStateForSubscription
    assertNotNull(tm.serviceState)
    revoke(Manifest.permission.READ_PHONE_STATE)
    if (context.applicationInfo.targetSdkVersion >= 31) {
      @Suppress("DEPRECATION")
      denied { tm.callState }
      denied { tm.callStateForSubscription }
    }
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

  /**
   * getLine1Number and getMeid answer without READ_PHONE_STATE. A concurrent getCallState must still throw: those
   * getters must not flip Robolectric's shared phone-state flag.
   */
  @Test
  fun overlappingTelephonyCallsDoNotLeakAGrant() {
    val tm = context.getSystemService(TelephonyManager::class.java)
    revoke(Manifest.permission.READ_PHONE_STATE)
    grant(Manifest.permission.READ_PHONE_NUMBERS)
    val start = CountDownLatch(1)
    val leaked = AtomicInteger()
    val pool = Executors.newFixedThreadPool(2)
    try {
      val unguarded = pool.submit {
        start.await()
        repeat(2_000) {
          tm.line1Number
          tm.meid
        }
      }
      val guarded = pool.submit {
        start.await()
        repeat(2_000) {
          try {
            tm.serviceState
            leaked.incrementAndGet()
          } catch (_: SecurityException) {
          }
        }
      }
      start.countDown()
      unguarded.get(30, TimeUnit.SECONDS)
      guarded.get(30, TimeUnit.SECONDS)
    } finally {
      pool.shutdownNow()
      revoke(Manifest.permission.READ_PHONE_NUMBERS)
    }
    assertEquals("getServiceState observed a temporary READ_PHONE_STATE grant", 0, leaked.get())
  }

  @Test
  fun networkTypesAcceptReadBasicPhoneState() {
    assumeTrue(context.applicationInfo.targetSdkVersion >= 30)
    val tm = context.getSystemService(TelephonyManager::class.java)
    denied { tm.dataNetworkType }
    denied { tm.voiceNetworkType }
    @Suppress("DEPRECATION")
    denied { tm.networkType }
    grant(Manifest.permission.READ_BASIC_PHONE_STATE)
    tm.dataNetworkType
    tm.voiceNetworkType
    @Suppress("DEPRECATION")
    tm.networkType
    revoke(Manifest.permission.READ_BASIC_PHONE_STATE)
    denied { tm.dataNetworkType }
    denied { tm.voiceNetworkType }
    @Suppress("DEPRECATION")
    denied { tm.networkType }
    grant(Manifest.permission.READ_PHONE_STATE)
    tm.dataNetworkType
    tm.voiceNetworkType
    @Suppress("DEPRECATION")
    tm.networkType
    revoke(Manifest.permission.READ_PHONE_STATE)
  }

  @Test
  fun phoneAccountFollowsReadPhoneNumbersFromTarget31() {
    assumeTrue(context.applicationInfo.targetSdkVersion >= 31)
    val telecom = context.getSystemService(TelecomManager::class.java)
    val handle = PhoneAccountHandle(ComponentName(context, "Missing"), "id")
    denied { telecom.getPhoneAccount(handle) }
    grant(Manifest.permission.READ_PHONE_NUMBERS)
    telecom.getPhoneAccount(handle)
    revoke(Manifest.permission.READ_PHONE_NUMBERS)
    denied { telecom.getPhoneAccount(handle) }
  }

  @Test
  fun placeCallAcceptsManageOwnCallsOnly() {
    val telecom = context.getSystemService(TelecomManager::class.java)
    val uri = Uri.parse("tel:5551234")
    val handle = PhoneAccountHandle(ComponentName(context, "SelfManagedConnectionService"), "self-managed")
    val account = PhoneAccount.builder(handle, "Self-managed")
      .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED)
      .build()
    val extras = Bundle().apply {
      putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, handle)
    }
    val unregisteredExtras = Bundle().apply {
      putParcelable(
        TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE,
        PhoneAccountHandle(ComponentName(context, "Unregistered"), "missing"),
      )
    }
    try {
      grant(Manifest.permission.MANAGE_OWN_CALLS)
      telecom.registerPhoneAccount(account)
      // Non-self-managed calls still require CALL_PHONE even when MANAGE_OWN_CALLS is held.
      denied { telecom.placeCall(uri, null) }
      denied { telecom.placeCall(uri, unregisteredExtras) }
      // A self-managed call naming the caller's own registered PhoneAccount succeeds with MANAGE_OWN_CALLS alone.
      telecom.placeCall(uri, extras)
      revoke(Manifest.permission.MANAGE_OWN_CALLS)
      denied { telecom.placeCall(uri, extras) }
      denied { telecom.placeCall(uri, null) }
      grant(Manifest.permission.CALL_PHONE)
      telecom.placeCall(uri, null)
    } finally {
      revoke(Manifest.permission.MANAGE_OWN_CALLS)
      revoke(Manifest.permission.CALL_PHONE)
      telecom.unregisterPhoneAccount(handle)
    }
  }

  /**
   * Runtime telephony starts denied at install. A Maestro cold restart applies `apksim.maestroPermissions` before
   * Application.onCreate, so a saved grant or revoke is already in force when this test reads TelephonyManager.
   */
  @Test
  fun telephonyFollowsInstallAndMaestroRestart() {
    val tm = context.getSystemService(TelephonyManager::class.java)
    val changes = System.getProperty("apksim.maestroPermissions") ?: ""
    val granted = context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED
    when {
      changes.split(',').any { it == "+${Manifest.permission.READ_PHONE_STATE}" } -> {
        assertTrue("cold restart kept the Maestro grant", granted)
        tm.serviceState
      }
      changes.split(',').any { it == "-${Manifest.permission.READ_PHONE_STATE}" } -> {
        assertFalse("cold restart kept the Maestro revoke", granted)
        denied { tm.serviceState }
      }
      else -> {
        assertFalse("READ_PHONE_STATE waits for a grant at install", granted)
        denied { tm.serviceState }
      }
    }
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
    revoke(Manifest.permission.USE_BIOMETRIC)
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
