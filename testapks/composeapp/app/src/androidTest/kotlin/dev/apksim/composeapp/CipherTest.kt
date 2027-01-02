package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.security.InvalidKeyException
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.interfaces.PBEKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.PBEParameterSpec
import javax.crypto.spec.SecretKeySpec
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith

/**
 * One AES/GCM cipher with a fixed key and IV for every value an app encrypts, as one app does at startup: Android's
 * provider lets it be set up again with the same key and IV (unsafe, but that is what the app gets on a device).
 */
@RunWith(AndroidJUnit4::class)
class CipherTest {
  @Test
  fun aesGcmCanBeSetUpAgainWithTheSameKeyAndIv() {
    val key = SecretKeySpec(ByteArray(16) { it.toByte() }, "AES")
    val spec = GCMParameterSpec(128, ByteArray(12) { (it * 3).toByte() })
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    val sealed = (1..3).map {
      cipher.init(Cipher.ENCRYPT_MODE, key, spec)
      cipher.doFinal("value".toByteArray())
    }
    // The same key, IV and data: the same ciphertext each time, and it decrypts.
    assertArrayEquals(sealed[0], sealed[2])
    cipher.init(Cipher.DECRYPT_MODE, key, spec)
    assertArrayEquals("value".toByteArray(), cipher.doFinal(sealed[1]))
  }

  /** Bouncy Castle's on Android, by any of its names, with a salt of 16 characters: the JDK's takes 8 bytes only. */
  @Test
  fun passwordBasedEncryptionTakesASaltOfAnyLength() {
    val salt = PBEParameterSpec("0123456789abcdef".toByteArray(), 20)
    for (name in listOf("PBEWithMD5AndDES", "pbewithsha1anddes")) {
      val key = SecretKeyFactory.getInstance(name).generateSecret(PBEKeySpec("secret".toCharArray()))
      val cipher = Cipher.getInstance(name)
      cipher.init(Cipher.ENCRYPT_MODE, key, salt)
      val sealed = cipher.doFinal("value".toByteArray())
      cipher.init(Cipher.DECRYPT_MODE, key, salt)
      assertArrayEquals(name, "value".toByteArray(), cipher.doFinal(sealed))
      // The salt and the count may come with the key instead.
      val salted = SecretKeyFactory.getInstance(name).generateSecret(PBEKeySpec("secret".toCharArray(), salt.salt, salt.iterationCount))
      assertArrayEquals(salt.salt, (salted as PBEKey).salt)
      assertEquals(8, salted.encoded.size)
      cipher.init(Cipher.DECRYPT_MODE, salted)
      assertArrayEquals("$name, a key with its salt", "value".toByteArray(), cipher.doFinal(sealed))
      assertThrows(InvalidKeyException::class.java) { cipher.init(Cipher.ENCRYPT_MODE, key) }
    }
  }
}
