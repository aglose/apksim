package dev.apksim.composeapp

import android.content.pm.PackageManager
import android.content.pm.SigningInfo
import android.content.pm.SigningInfoException
import android.os.Build
import android.os.Parcel
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

/**
 * PackageManager.getVerifiedSigningInfo: who signed an APK file, once its signature is checked over the whole file. The
 * framework maps the file into a java.nio.DirectByteBuffer to digest it, which a JVM keeps to itself, so any APK signed
 * with scheme v2 or later threw IllegalAccessError; a v1 one was refused, as its reader's native methods found no entries
 * (issue 1096). The APKs come from Google's apksigner (scripts/make-signing-fixtures.sh), whose `verify --print-certs`
 * gave the digests below.
 */
@RunWith(AndroidJUnit4::class)
class VerifiedSigningInfoTest {
  @get:Rule val folder = TemporaryFolder()

  @Before fun onApi35() = assumeTrue("API 35", Build.VERSION.SDK_INT >= 35)

  private fun fixture(name: String): ByteArray =
    InstrumentationRegistry.getInstrumentation().context.assets.open("signing/$name.apk").use { it.readBytes() }

  private fun file(bytes: ByteArray) = folder.newFile().apply { writeBytes(bytes) }.path

  private fun verified(bytes: ByteArray, atLeast: Int = SigningInfo.VERSION_JAR) =
    PackageManager.getVerifiedSigningInfo(file(bytes), atLeast)

  private fun verified(name: String, atLeast: Int = SigningInfo.VERSION_JAR) = verified(fixture(name), atLeast)

  private fun refused(bytes: ByteArray, atLeast: Int = SigningInfo.VERSION_JAR): SigningInfoException =
    assertThrows(SigningInfoException::class.java) { verified(bytes, atLeast) }

  private fun Array<android.content.pm.Signature>.digests() =
    map { s -> MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) } }

  private fun assertSigners(info: SigningInfo, scheme: Int, vararg certs: String) {
    assertEquals(scheme, info.schemeVersion)
    assertEquals(certs.toSet(), info.apkContentsSigners.digests().toSet())
    assertEquals(certs.size, info.apkContentsSigners.size)
    assertEquals(certs.size > 1, info.hasMultipleSigners())
    assertEquals(certs.size, info.publicKeys.size)
  }

  /** One byte of the file changed: at [at], from the end when negative. */
  private fun ByteArray.changed(at: Int) = clone().also { val i = if (at < 0) size + at else at; it[i] = (it[i] + 1).toByte() }

  private fun ByteArray.indexOf(text: String) = String(this, Charsets.ISO_8859_1).indexOf(text).also { assertTrue(text, it > 0) }

  @Test
  fun eachSchemeNamesItsSigners() {
    assertSigners(verified("v1-rsa"), SigningInfo.VERSION_JAR, RSA)
    assertSigners(verified("v1-three"), SigningInfo.VERSION_JAR, EC, RSA, DSA)
    assertSigners(verified("v1-v2-rsa"), SigningInfo.VERSION_SIGNING_BLOCK_V2, RSA)
    assertSigners(verified("v2-ec"), SigningInfo.VERSION_SIGNING_BLOCK_V2, EC)
    assertSigners(verified("v2-dsa-rsa"), SigningInfo.VERSION_SIGNING_BLOCK_V2, DSA, RSA)
    assertSigners(verified("v2-verity"), SigningInfo.VERSION_SIGNING_BLOCK_V2, RSA)
    assertSigners(verified("v3-rotated"), SigningInfo.VERSION_SIGNING_BLOCK_V3, EC)
  }

  @Test
  fun aRotatedKeyComesWithItsHistory() {
    val rotated = verified("v3-rotated")
    assertTrue(rotated.hasPastSigningCertificates())
    assertEquals(listOf(RSA, EC), rotated.signingCertificateHistory!!.digests())
    // One signer that never changed is its own history; several have none.
    val single = verified("v2-ec")
    assertFalse(single.hasPastSigningCertificates())
    assertEquals(listOf(EC), single.signingCertificateHistory!!.digests())
    assertNull(verified("v2-dsa-rsa").signingCertificateHistory)
  }

  @Test
  fun theAnswerSurvivesAParcel() {
    val info = verified("v3-rotated")
    val parcel = Parcel.obtain()
    try {
      info.writeToParcel(parcel, 0)
      parcel.setDataPosition(0)
      val copy = SigningInfo.CREATOR.createFromParcel(parcel)
      assertSigners(copy, SigningInfo.VERSION_SIGNING_BLOCK_V3, EC)
      assertArrayEquals(info.signingCertificateHistory, copy.signingCertificateHistory)
      assertTrue(info.signersMatchExactly(copy))
    } finally {
      parcel.recycle()
    }
  }

  /** The app's own APK, installed from many megabytes: read in several of the scheme's 1 MB chunks. */
  @Test
  fun theAppsOwnApkIsSignedByWhomThePackageManagerSays() {
    val context = InstrumentationRegistry.getInstrumentation().targetContext
    val installed = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_SIGNING_CERTIFICATES).signingInfo!!
    val apk = File(context.applicationInfo.sourceDir)
    assertTrue("${apk.length()}", apk.length() > 3 shl 20)
    val info = PackageManager.getVerifiedSigningInfo(apk.path, SigningInfo.VERSION_SIGNING_BLOCK_V2)
    assertArrayEquals(installed.apkContentsSigners, info.apkContentsSigners)
    assertArrayEquals(installed.signingCertificateHistory, info.signingCertificateHistory)
    assertEquals(installed.schemeVersion, info.schemeVersion)
    assertTrue(installed.signersMatchExactly(info))
  }

  @Test
  fun aSchemeOlderThanAskedForIsRefused() {
    val v1 = fixture("v1-rsa")
    val v2 = fixture("v2-ec")
    val v3 = fixture("v3-rotated")
    val asked = listOf(SigningInfo.VERSION_JAR, SigningInfo.VERSION_SIGNING_BLOCK_V2, SigningInfo.VERSION_SIGNING_BLOCK_V3,
      SigningInfo.VERSION_SIGNING_BLOCK_V4)
    for ((signed, apk) in listOf(v1, v2, v3).withIndex()) {
      for ((i, atLeast) in asked.withIndex()) {
        if (i <= signed) {
          assertEquals("${signed + 1} for $atLeast", asked[signed], verified(apk, atLeast).schemeVersion)
        } else {
          assertEquals("${signed + 1} for $atLeast", NO_CERTIFICATES, refused(apk, atLeast).code)
        }
      }
    }
  }

  @Test
  fun anUnsignedFileIsRefused() {
    assertEquals(NO_CERTIFICATES, refused(fixture("unsigned")).code)
    assertEquals(NO_CERTIFICATES, refused("not an archive".toByteArray()).code)
    val missing = File(folder.root, "missing.apk").path
    assertEquals(NO_CERTIFICATES, assertThrows(SigningInfoException::class.java) {
      PackageManager.getVerifiedSigningInfo(missing, SigningInfo.VERSION_JAR)
    }.code)
  }

  /** v2 and v3 sign the file: a byte changed in an entry, in a name of the central directory or in its end is found. */
  @Test
  fun aChangedFileIsRefused() {
    for (name in listOf("v2-ec", "v2-dsa-rsa", "v2-verity", "v3-rotated")) {
      val apk = fixture(name)
      val directory = String(apk, Charsets.ISO_8859_1).lastIndexOf("assets/stored.txt")
      for (at in listOf(apk.indexOf("a stored entry"), directory)) {
        val e = refused(apk.changed(at))
        assertEquals("$name at $at: $e", NO_CERTIFICATES, e.code)
        assertTrue("$name at $at: ${e.cause}", generateSequence<Throwable>(e) { it.cause }.any { it is SecurityException })
      }
    }
  }

  /** The archive written again, each entry as [edit] gives it back; null leaves it out. */
  private fun rewritten(apk: ByteArray, extra: Map<String, ByteArray> = emptyMap(), edit: (String, ByteArray) -> ByteArray?): ByteArray {
    val out = ByteArrayOutputStream()
    ZipOutputStream(out).use { zip ->
      fun add(name: String, data: ByteArray) {
        zip.putNextEntry(ZipEntry(name))
        zip.write(data)
      }
      ZipInputStream(apk.inputStream()).use { from ->
        generateSequence { from.nextEntry }.forEach { entry -> edit(entry.name, from.readBytes())?.let { add(entry.name, it) } }
      }
      extra.forEach { (name, data) -> add(name, data) }
    }
    return out.toByteArray()
  }

  /** v1 signs the entries one by one, not the file. */
  @Test
  fun aChangedV1FileIsRefused() {
    val apk = fixture("v1-rsa")
    assertSigners(verified(rewritten(apk) { _, data -> data }), SigningInfo.VERSION_JAR, RSA)
    assertSigners(verified(rewritten(apk, mapOf("META-INF/more" to byteArrayOf(1))) { _, data -> data }), SigningInfo.VERSION_JAR, RSA)

    fun assertRefused(why: String, bytes: ByteArray) {
      val e = refused(bytes)
      assertTrue("$why: ${e.message} ${e.cause}", generateSequence<Throwable>(e) { it.cause }.any { why in it.message.orEmpty() })
    }
    fun changed(entry: String, at: Int) = rewritten(apk) { name, data -> if (name == entry) data.changed(at) else data }
    assertRefused("META-INF/MANIFEST.MF has invalid digest for assets/stored.txt", changed("assets/stored.txt", 0))
    assertRefused("META-INF/RSA.SF has invalid digest for ", changed("META-INF/MANIFEST.MF", -8))  // in the last entry's digest
    assertRefused("failed verification of META-INF/RSA.SF", changed("META-INF/RSA.SF", -8))
    assertRefused("failed verification of META-INF/RSA.SF", changed("META-INF/RSA.RSA", -1))  // in the signature itself
    assertRefused("in manifest does not exist", rewritten(apk) { name, data -> data.takeIf { name != "assets/empty" } })
    assertRefused("has no certificates at entry assets/more", rewritten(apk, mapOf("assets/more" to byteArrayOf(1))) { _, data -> data })
    // What the package manager's strict reader takes for no archive: two entries of one name, something after its end.
    val twins = rewritten(apk, mapOf("assets/stored.tx2" to byteArrayOf(1))) { _, data -> data }
    val latin1 = Charsets.ISO_8859_1
    assertRefused("Duplicate entry", String(twins, latin1).replace("assets/stored.tx2", "assets/stored.txt").toByteArray(latin1))
    assertRefused("Invalid file", apk + 0)
    // The local header's name is no longer the central directory's: the reader does not take the entry for one it has.
    assertRefused("in manifest does not exist", apk.changed(apk.indexOf("assets/stored.txt")))
  }

  /** The strict reader inflates every entry that is not stored, whatever number it gives its method, and v1 does not sign that. */
  @Test
  fun aV1EntryWithAnUnknownMethodIsRead() {
    val apk = fixture("v1-rsa")
    val name = "assets/deflated.txt"
    val central = String(apk, Charsets.ISO_8859_1).lastIndexOf(name) - 46  // the record's method is its bytes 10 and 11
    assertEquals(ZipEntry.DEFLATED, apk[central + 10].toInt())
    apk[central + 10] = 99
    assertSigners(verified(apk), SigningInfo.VERSION_JAR, RSA)
  }

  /** The v1 signature that is left says a v2 one was made too. */
  @Test
  fun aFileWhoseV2SignatureWasCutOutIsRefused() {
    val e = refused(fixture("v2-stripped"))
    assertEquals(NO_CERTIFICATES, e.code)
    assertTrue("${e.cause}", e.cause!!.message!!.contains("Signature stripped?"))
  }

  private companion object {
    /** PackageManager.INSTALL_PARSE_FAILED_NO_CERTIFICATES, hidden API. */
    const val NO_CERTIFICATES = -103
    const val RSA = "34e4d6f593c7e52495c17712474fd461be8f2d159920160c12a0829c10f69fed"
    const val EC = "790d6804cf2caa5ffbcd7ea4856016f3f8648765192b7820a5dba8fdd4f67018"
    const val DSA = "e82429d2c4893e9d2f34b23b9934d916e9e7159879e1f3ba4cacc61fa1c41b9e"
  }
}
