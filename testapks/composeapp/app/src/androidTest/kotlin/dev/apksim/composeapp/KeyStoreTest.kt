package dev.apksim.composeapp

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.KeyProtection
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.Signature
import java.security.cert.CertificateFactory
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** The default keystore type is Android's, BKS, and AndroidKeyStore supports the KeyStore.Entry API without passwords. */
@RunWith(AndroidJUnit4::class)
class KeyStoreTest {
  @Test
  fun theDefaultKeyStoreTypeIsBksAndLoads() {
    assertEquals("BKS", KeyStore.getDefaultType())
    val password = "secret".toCharArray()
    val written = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
      load(null, password)
      setEntry("k", KeyStore.SecretKeyEntry(SecretKeySpec(ByteArray(16) { 7 }, "AES")), KeyStore.PasswordProtection(password))
    }
    val bytes = ByteArrayOutputStream().also { written.store(it, password) }.toByteArray()
    val read = KeyStore.getInstance(KeyStore.getDefaultType()).apply { load(ByteArrayInputStream(bytes), password) }
    assertNotNull(read.getKey("k", password))
  }

  @Test
  fun androidKeyStoreSecretKeyEntryRoundTripsWithoutPassword() {
    val alias = "apksim_entry_secret"
    val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    try {
      ks.deleteEntry(alias)
      assertNull(ks.getEntry(alias, null))
      assertFalse(ks.entryInstanceOf(alias, KeyStore.SecretKeyEntry::class.java))

      KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
        init(
          KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
          )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        )
      }.generateKey()

      assertTrue(ks.entryInstanceOf(alias, KeyStore.SecretKeyEntry::class.java))
      assertFalse(ks.entryInstanceOf(alias, KeyStore.PrivateKeyEntry::class.java))
      assertFalse(ks.entryInstanceOf(alias, KeyStore.TrustedCertificateEntry::class.java))

      val entry = ks.getEntry(alias, null) as KeyStore.SecretKeyEntry
      val plain = "token-payload".toByteArray()
      val enc = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, entry.secretKey) }
      val sealed = enc.doFinal(plain)
      val dec = Cipher.getInstance("AES/GCM/NoPadding").apply {
        init(Cipher.DECRYPT_MODE, entry.secretKey, GCMParameterSpec(128, enc.iv))
      }
      assertArrayEquals(plain, dec.doFinal(sealed))
    } finally {
      ks.deleteEntry(alias)
    }
  }

  @Test
  fun androidKeyStorePrivateKeyEntryRoundTripsWithoutPassword() {
    val alias = "apksim_entry_ec"
    val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    try {
      ks.deleteEntry(alias)
      KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
        initialize(
          KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setDigests(KeyProperties.DIGEST_SHA256)
            .build()
        )
      }.generateKeyPair()

      assertTrue(ks.entryInstanceOf(alias, KeyStore.PrivateKeyEntry::class.java))
      assertFalse(ks.entryInstanceOf(alias, KeyStore.SecretKeyEntry::class.java))
      assertFalse(ks.entryInstanceOf(alias, KeyStore.TrustedCertificateEntry::class.java))

      val entry = ks.getEntry(alias, null) as KeyStore.PrivateKeyEntry
      val msg = "signed-payload".toByteArray()
      val sig = Signature.getInstance("SHA256withECDSA").apply {
        initSign(entry.privateKey)
        update(msg)
      }.sign()
      val verified = Signature.getInstance("SHA256withECDSA").apply {
        initVerify(entry.certificate.publicKey)
        update(msg)
      }.verify(sig)
      assertTrue(verified)
    } finally {
      ks.deleteEntry(alias)
    }
  }

  @Test
  fun androidKeyStoreSetEntryImportsSecretKeyAndTrustedCertificate() {
    val secretAlias = "apksim_set_secret"
    val pairAlias = "apksim_set_pair"
    val certAlias = "apksim_set_cert"
    val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    try {
      ks.deleteEntry(secretAlias)
      ks.deleteEntry(pairAlias)
      ks.deleteEntry(certAlias)

      val rawKey = SecretKeySpec(ByteArray(32) { (it + 1).toByte() }, KeyProperties.KEY_ALGORITHM_AES)
      val prot = KeyProtection.Builder(KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
        .build()
      ks.setEntry(secretAlias, KeyStore.SecretKeyEntry(rawKey), prot)
      assertTrue(ks.entryInstanceOf(secretAlias, KeyStore.SecretKeyEntry::class.java))
      val secretEntry = ks.getEntry(secretAlias, null) as KeyStore.SecretKeyEntry
      val enc = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, secretEntry.secretKey) }
      val sealed = enc.doFinal("imported".toByteArray())
      val dec = Cipher.getInstance("AES/GCM/NoPadding").apply {
        init(Cipher.DECRYPT_MODE, secretEntry.secretKey, GCMParameterSpec(128, enc.iv))
      }
      assertEquals("imported", String(dec.doFinal(sealed)))

      KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
        initialize(
          KeyGenParameterSpec.Builder(pairAlias, KeyProperties.PURPOSE_SIGN)
            .setDigests(KeyProperties.DIGEST_SHA256)
            .build()
        )
      }.generateKeyPair()
      val cert = ks.getCertificate(pairAlias)
      assertNotNull(cert)
      ks.setEntry(certAlias, KeyStore.TrustedCertificateEntry(cert), null)
      assertTrue(ks.entryInstanceOf(certAlias, KeyStore.TrustedCertificateEntry::class.java))
      assertFalse(ks.entryInstanceOf(certAlias, KeyStore.SecretKeyEntry::class.java))
      val certEntry = ks.getEntry(certAlias, null) as KeyStore.TrustedCertificateEntry
      assertArrayEquals(cert.publicKey.encoded, certEntry.trustedCertificate.publicKey.encoded)

      // Replaces the entry above; the certificate itself comes back, not only its public key.
      val x509 = CertificateFactory.getInstance("X.509")
        .generateCertificate(ByteArrayInputStream(Base64.getDecoder().decode(TRUSTED_CERT)))
      ks.setEntry(certAlias, KeyStore.TrustedCertificateEntry(x509), null)
      assertEquals(x509, (ks.getEntry(certAlias, null) as KeyStore.TrustedCertificateEntry).trustedCertificate)
    } finally {
      ks.deleteEntry(secretAlias)
      ks.deleteEntry(pairAlias)
      ks.deleteEntry(certAlias)
    }
  }

  private companion object {
    /** A self-signed EC certificate made for this test, CN=standalone.example. */
    const val TRUSTED_CERT =
      "MIIBUTCB+aADAgECAggBYN7YYgfvTTAKBggqhkjOPQQDAzAdMRswGQYDVQQDExJzdGFuZGFsb25lLmV4YW1wbGUwIBcNMjYxMjIx" +
        "MjEwNzI3WhgPMjEyNjExMjcyMTA3MjdaMB0xGzAZBgNVBAMTEnN0YW5kYWxvbmUuZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49" +
        "AwEHA0IABKXF/SUtO2ANZ5bvkCtbLK7A5L/gPkpXezwORJUtMMa75E8ioIhyKU6MMPsihX3Gf6Q1E+z5Ue5Xy3lK1+Yk8I+jITAf" +
        "MB0GA1UdDgQWBBRfaaE9gvUvPaPC1iCUylN/VLGkBjAKBggqhkjOPQQDAwNHADBEAiBpWhr+mgEWzvj9WyRteUPjvhLWS1ues036" +
        "5Sc495WdgAIgecDWNG5TTUg542cMDMRCrsEzmsvtLtZQq7NtI/UAbIo="
  }
}
