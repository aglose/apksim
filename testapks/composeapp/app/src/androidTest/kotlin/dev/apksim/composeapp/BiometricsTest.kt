package dev.apksim.composeapp

import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A device has a fingerprint only with a secure screen lock, and apps ask for both. scripts/ci-tests.sh runs it with
 * `--biometrics enrolled` and `-e biometrics enrolled`, and the suite without either.
 */
@RunWith(AndroidJUnit4::class)
class BiometricsTest {
  private val context = InstrumentationRegistry.getInstrumentation().targetContext
  private val keyguard = context.getSystemService(KeyguardManager::class.java)
  private val canAuthenticate
    get() = context.getSystemService(BiometricManager::class.java).canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)

  @Test fun anEnrolledFingerprintMeansASecureLock() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("biometrics") == "enrolled")
    assertEquals(BiometricManager.BIOMETRIC_SUCCESS, canAuthenticate)
    assertTrue(keyguard.isDeviceSecure)
    assertTrue(keyguard.isKeyguardSecure)
    // The PIN screen is Settings' own: an intent for it, if there is one, is one the app can open.
    @Suppress("DEPRECATION") val confirm = keyguard.createConfirmDeviceCredentialIntent("Unlock", null)
    assertTrue("$confirm", confirm == null || confirm.resolveActivity(context.packageManager) != null)
  }

  @Test fun noSecureLockMeansNoFingerprint() {
    assumeTrue(!keyguard.isDeviceSecure)
    assertEquals(false, keyguard.isKeyguardSecure)
    assertTrue(canAuthenticate != BiometricManager.BIOMETRIC_SUCCESS)
  }
}
