package dev.apksim.composeapp

import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import androidx.activity.ComponentActivity
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.Executor
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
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
  }

  /**
   * The app lock's own code: a secure lock, so start the confirm screen for a result. A test run only records such a
   * start (docs/internals/instrumentation-tests.md), so no result is waited for; a running instance, with no Settings,
   * answers RESULT_CANCELED. On a device this opens the PIN screen, so run it on apksim only.
   */
  @Test fun theConfirmCredentialIntentOfASecureLockCanBeStarted() {
    assumeTrue(InstrumentationRegistry.getArguments().getString("biometrics") == "enrolled")
    assertTrue(keyguard.isKeyguardSecure)
    @Suppress("DEPRECATION") val confirm = keyguard.createConfirmDeviceCredentialIntent("Unlock", null)
    assertNotNull(confirm)
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.onActivity { it.startActivityForResult(confirm!!, 1) }
    }
  }

  /** What androidx.biometric asks every time. Identity Check is never on here: 20 is BIOMETRIC_ERROR_IDENTITY_CHECK_NOT_ACTIVE. */
  @Test fun identityCheckIsNotActive() {
    assumeTrue(Build.VERSION.SDK_INT >= 36)
    val manager = context.getSystemService(BiometricManager::class.java)
    val identityCheck = 1 shl 16 // newer than the SDK this is compiled with
    assertEquals(20, manager.canAuthenticate(identityCheck))
    assertEquals(canAuthenticate, manager.canAuthenticate(identityCheck or BiometricManager.Authenticators.BIOMETRIC_STRONG))
  }

  @Test fun aPromptForIdentityCheckAloneIsRefused() {
    assumeTrue(Build.VERSION.SDK_INT >= 36)
    val answer = LinkedBlockingQueue<Int>()
    val executor = Executor { it.run() }
    ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
      scenario.onActivity {
        BiometricPrompt.Builder(it).setTitle("Unlock").setAllowedAuthenticators(1 shl 16)
          .setNegativeButton("Back", executor) { _, _ -> answer.add(-1) }.build()
          .authenticate(CancellationSignal(), executor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationError(code: Int, message: CharSequence?) { answer.add(code) }
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult?) { answer.add(0) }
          })
      }
      assertEquals(20, answer.poll(5, TimeUnit.SECONDS))
    }
  }

  @Test fun noSecureLockMeansNoFingerprint() {
    assumeTrue(!keyguard.isDeviceSecure)
    assertEquals(false, keyguard.isKeyguardSecure)
    @Suppress("DEPRECATION") assertNull(keyguard.createConfirmDeviceCredentialIntent("Unlock", null))
    assertTrue(canAuthenticate != BiometricManager.BIOMETRIC_SUCCESS)
  }
}
