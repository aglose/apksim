package dev.apksim.composeapp

import android.content.Context
import android.content.pm.PackageManager
import android.os.Process
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.security.MessageDigest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * PackageManager exposes the running APK's signing certificates for the app's own package via GET_SIGNATURES,
 * GET_SIGNING_CERTIFICATES and hasSigningCertificate (issue 800).
 */
@RunWith(AndroidJUnit4::class)
class PackageSignaturesTest {
  @Suppress("DEPRECATION")
  @Test
  fun ownPackageReportsApkSigningCertificates() {
    val ctx = ApplicationProvider.getApplicationContext<Context>()
    val pm = ctx.packageManager
    val pkg = ctx.packageName

    val plain = pm.getPackageInfo(pkg, 0)
    assertNull("flags=0 must not populate signatures", plain.signatures)
    assertNull("flags=0 must not populate signingInfo", plain.signingInfo)

    val legacy = pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES)
    val sigs = legacy.signatures
    assertNotNull("GET_SIGNATURES must populate signatures", sigs)
    assertTrue("expected at least one signer", sigs!!.isNotEmpty())
    assertNull("GET_SIGNATURES alone must not populate signingInfo", legacy.signingInfo)

    val modern = pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES)
    val info = modern.signingInfo
    assertNotNull("GET_SIGNING_CERTIFICATES must populate signingInfo", info)
    assertNull("GET_SIGNING_CERTIFICATES alone must not populate signatures", modern.signatures)
    val signers = info!!.apkContentsSigners
    assertNotNull(signers)
    assertEquals(sigs.size, signers.size)
    assertArrayEquals(sigs[0].toByteArray(), signers[0].toByteArray())
    assertFalse(info.hasMultipleSigners())
    assertFalse(info.hasPastSigningCertificates())

    val flagsObj = pm.getPackageInfo(pkg, PackageManager.PackageInfoFlags.of(PackageManager.GET_SIGNING_CERTIFICATES.toLong()))
    assertNotNull(flagsObj.signingInfo)
    assertArrayEquals(sigs[0].toByteArray(), flagsObj.signingInfo!!.apkContentsSigners[0].toByteArray())

    val der = sigs[0].toByteArray()
    val sha256 = MessageDigest.getInstance("SHA-256").digest(der)
    val wrong = ByteArray(sha256.size) { 0x5a }

    assertTrue(pm.hasSigningCertificate(pkg, der, PackageManager.CERT_INPUT_RAW_X509))
    assertFalse(pm.hasSigningCertificate(pkg, wrong, PackageManager.CERT_INPUT_RAW_X509))
    assertTrue(pm.hasSigningCertificate(pkg, sha256, PackageManager.CERT_INPUT_SHA256))
    assertFalse(pm.hasSigningCertificate(pkg, wrong, PackageManager.CERT_INPUT_SHA256))
    assertTrue(pm.hasSigningCertificate(Process.myUid(), sha256, PackageManager.CERT_INPUT_SHA256))
    assertFalse(pm.hasSigningCertificate("no.such.package", sha256, PackageManager.CERT_INPUT_SHA256))
    assertThrows(IllegalArgumentException::class.java) {
      pm.hasSigningCertificate(pkg, sha256, 99)
    }
  }
}
