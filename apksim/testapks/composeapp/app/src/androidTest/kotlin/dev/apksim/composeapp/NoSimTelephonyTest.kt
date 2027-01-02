package dev.apksim.composeapp

import android.Manifest
import android.content.IntentFilter
import android.telecom.TelecomManager
import android.telephony.ServiceState
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NoSimTelephonyTest {
    @Test
    fun noSimAnswersAreConsistentAndNonNull() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val ctx = instrumentation.targetContext
        // getServiceState needs READ_PHONE_STATE and getOwnSelfManagedPhoneAccounts MANAGE_OWN_CALLS, as on a device.
        instrumentation.uiAutomation.grantRuntimePermission(ctx.packageName, Manifest.permission.READ_PHONE_STATE)
        instrumentation.uiAutomation.grantRuntimePermission(ctx.packageName, Manifest.permission.MANAGE_OWN_CALLS)

        val tm = ctx.getSystemService(TelephonyManager::class.java)
        assertEquals("", tm.simOperatorName)

        val serviceState = tm.serviceState
        assertNotNull("getServiceState() should not be null", serviceState)
        assertEquals(ServiceState.STATE_OUT_OF_SERVICE, serviceState!!.state)

        val signalStrength = tm.signalStrength
        assertNotNull("getSignalStrength() should not be null", signalStrength)

        val sms = ctx.getSystemService(SmsManager::class.java)
        assertEquals(SubscriptionManager.INVALID_SUBSCRIPTION_ID, sms.subscriptionId)

        val telecom = ctx.getSystemService(TelecomManager::class.java)
        val selfManaged = telecom.ownSelfManagedPhoneAccounts
        assertNotNull(selfManaged)
        assertTrue(selfManaged.isEmpty())

        val sticky = ctx.registerReceiver(null, IntentFilter("android.intent.action.SIM_STATE_CHANGED"))
        assertNotNull("sticky SIM_STATE_CHANGED should be present", sticky)
        assertEquals("ABSENT", sticky!!.getStringExtra("ss"))
    }
}
