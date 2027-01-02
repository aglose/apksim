package dev.apksim.composeapp

import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The system's CA certificates as files, where code with a TLS library of its own looks for them (Dart's BoringSSL, a
 * Rust or Go library): a PEM file per root, named after its subject's hash as `openssl x509 -subject_hash_old` has it.
 */
@RunWith(AndroidJUnit4::class)
class CaFolderTest {
  @Test fun theConscryptModulesFolderHasTheRoots() = check("/apex/com.android.conscrypt/cacerts")

  @Test fun theSystemsFolderHasTheRoots() = check("/system/etc/security/cacerts")

  // As a device's read-only partitions: a root check tries this, and what went through stayed for the APK's next launches.
  // Not in the Linux image, whose folder can be changed.
  @Test fun neitherFolderCanBeChanged() {
    val apksim = System.getProperties().stringPropertyNames().any { it.startsWith("apksim.") }
    assumeTrue(!apksim || System.getProperty("os.name").orEmpty().startsWith("Mac"))
    for (path in listOf("/apex/com.android.conscrypt/cacerts", "/system/etc/security/cacerts")) {
      val root = File(path).listFiles()!!.minBy { it.name }
      val text = root.readBytes()
      val made = File(path, "apksim.0")
      val changes = mapOf<String, () -> Boolean>(
        "canWrite of the folder" to { File(path).canWrite() },
        "canWrite of a file" to { root.canWrite() },
        "createNewFile" to { made.createNewFile() },
        "a new file's stream" to { FileOutputStream(made).close(); true },
        "a stream to append" to { FileOutputStream(root, true).close(); true },
        "RandomAccessFile" to { RandomAccessFile(root, "rw").close(); true },
        "setReadOnly" to { root.setReadOnly() && root.setWritable(true) },
        "mkdir" to { File(path, "apksim").run { mkdir() && delete() } },
        "renameTo" to { root.renameTo(made) && made.renameTo(root) },
        "delete" to { root.delete().also { if (it) root.writeBytes(text) } },
      )
      val went = changes.filterValues { change -> try { change() } catch (e: IOException) { false } }.keys
      made.delete()
      assertEquals("changes in $path that went through", emptySet<String>(), went)
      assertTrue(root.name, root.readBytes().contentEquals(text))
    }
  }

  private fun check(path: String) {
    val files = File(path).listFiles() ?: throw AssertionError("$path cannot be listed")
    assertTrue("$path has ${files.size} files", files.size >= 50)
    val certificates = files.map { file ->
      val text = file.readText()
      val at = text.indexOf("-----BEGIN CERTIFICATE-----")
      assertTrue("${file.name} is no PEM file", at >= 0)
      val c = CertificateFactory.getInstance("X.509").generateCertificate(text.substring(at).byteInputStream()) as X509Certificate
      val md = MessageDigest.getInstance("MD5").digest(c.subjectX500Principal.encoded)
      val hash = (3 downTo 0).joinToString("") { "%02x".format(md[it]) }
      assertEquals("${file.name}, ${c.subjectX500Principal}", hash, file.name.substringBefore('.'))
      assertTrue(file.name, file.name.substringAfter('.').toInt() in 0..9)
      c.encoded.toList()
    }
    assertEquals("a root is there twice", certificates.size, certificates.toSet().size)
    // Java's TLS goes by the same ones.
    val managers = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(null as KeyStore?) }.trustManagers
    val known = managers.filterIsInstance<X509TrustManager>().flatMap { it.acceptedIssuers.toList() }.map { it.encoded.toList() }.toSet()
    assertTrue("Java trusts ${known.size} others", known.isEmpty() || certificates.any { it in known })
  }
}
