package dev.apksim.composeapp

import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayInputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.Socket
import java.net.URL
import java.security.KeyFactory
import java.security.KeyStore
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.PKCS8EncodedKeySpec
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLPeerUnverifiedException
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509KeyManager
import javax.net.ssl.X509TrustManager
import kotlin.concurrent.thread
import okhttp3.CertificatePinner
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * A TLS handshake the app refuses because it does not know the authority that signed the server's certificate is in
 * `network failures` with that reason, by every way an app makes one; a certificate refused for something else is not.
 * apksim only: the command is apksim's. The server is the test's own. The certificates are valid from 2020 to 2120.
 */
@RunWith(AndroidJUnit4::class)
class UntrustedAuthorityTest {
  private var server: SSLServerSocket? = null

  @Before
  fun onApksim() {
    assumeTrue("apksim's network command", Build.FINGERPRINT == "robolectric" || Build.FINGERPRINT.startsWith("apksim/standalone/"))
    failures(clear = true)
  }

  @After
  fun stop() {
    server?.close()
  }

  private fun failures(clear: Boolean = false): String {
    val pfd = InstrumentationRegistry.getInstrumentation().uiAutomation
      .executeShellCommand("apksim network failures" + if (clear) " clear" else "")
    return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().decodeToString().trim() }
  }

  private fun cert(pem: String) =
    CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(pem.trimIndent().toByteArray())) as X509Certificate

  /** Answers every request with "ok", with a certificate of the authority's, and sends [more] after it; its port. */
  private fun serve(certificate: String, vararg more: String): Int {
    val key = KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(Base64.decode(KEY, Base64.DEFAULT)))
    val store = KeyStore.getInstance("PKCS12").apply {
      load(null, null)
      setKeyEntry("s", key, CharArray(0), arrayOf(cert(certificate)))
    }
    val keys = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, CharArray(0)) }
    val sends = object : X509KeyManager by (keys.keyManagers.first() as X509KeyManager) {
      override fun getCertificateChain(alias: String) = arrayOf(cert(certificate), *more.map { cert(it) }.toTypedArray())
    }
    val tls = SSLContext.getInstance("TLS").apply { init(arrayOf(sends), null, null) }
    val s = tls.serverSocketFactory.createServerSocket(0, 8, InetAddress.getByName("127.0.0.1")) as SSLServerSocket
    server = s
    thread(isDaemon = true) {
      while (!s.isClosed) {
        try {
          s.accept().use { c ->
            val lines = c.getInputStream().bufferedReader()
            while (!lines.readLine().isNullOrEmpty()) Unit
            c.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".toByteArray())
          }
        } catch (_: IOException) {
          // the client refused
        }
      }
    }
    return s.localPort
  }

  private fun trusting(vararg anchors: X509Certificate?): X509TrustManager {
    val store = if (anchors.firstOrNull() == null) null else KeyStore.getInstance(KeyStore.getDefaultType()).apply {
      load(null, null)
      anchors.forEachIndexed { i, c -> setCertificateEntry("ca$i", c) }
    }
    return TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm()).apply { init(store) }
      .trustManagers.filterIsInstance<X509TrustManager>().first()
  }

  /** Where localhost is ::1 too, OkHttp throws what the address without a server says, so it gets only the server's. */
  private fun client(trust: X509TrustManager) = OkHttpClient.Builder()
    .dns(object : Dns {
      override fun lookup(hostname: String) = listOf(InetAddress.getByName("127.0.0.1"))
    })
    .sslSocketFactory(SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }.socketFactory, trust)

  private fun get(client: OkHttpClient, port: Int) =
    client.newCall(Request.Builder().url("https://localhost:$port/").build()).execute().use { it.body!!.string() }

  private val expected = "1 failed: localhost TLS handshake failed: the certificate's authority is not trusted: O=apksim tests,CN=Test Proxy CA"

  @Test
  fun okHttp() {
    val port = serve(GOOD)
    assertThrows(IOException::class.java) { get(OkHttpClient(), port) }
    assertEquals(expected, failures())
  }

  @Test
  fun httpUrlConnection() {
    val port = serve(GOOD)
    val c = URL("https://localhost:$port/").openConnection() as HttpURLConnection
    assertThrows(IOException::class.java) { c.responseCode }
    assertEquals(expected, failures())
  }

  /** The TLS an app makes itself, whose handshake it starts, or leaves to the first byte it sends. */
  @Test
  fun socketsOfTheApp() {
    val port = serve(GOOD)
    val factories = listOf(SSLSocketFactory.getDefault() as SSLSocketFactory, SSLContext.getDefault().socketFactory,
      HttpsURLConnection.getDefaultSSLSocketFactory(), SSLContext.getInstance("TLS").apply { init(null, null, null) }.socketFactory)
    for (f in factories) {
      failures(clear = true)
      (f.createSocket(Socket("127.0.0.1", port), "localhost", port, true) as SSLSocket).use { s ->
        assertThrows(IOException::class.java) { s.startHandshake() }
      }
      assertEquals(expected, failures())
    }
    failures(clear = true)
    SSLSocketFactory.getDefault().createSocket("localhost", port).use { s ->
      assertThrows(IOException::class.java) { s.getOutputStream().write(1) }
    }
    assertEquals(expected, failures())
  }

  /** The app's trust manager asks the platform's and says what it says: the authority is the platform's to have. */
  @Test
  fun aTrustManagerThatAsksThePlatforms() {
    val port = serve(GOOD)
    val platform = trusting(null)
    assertThrows(IOException::class.java) { get(client(object : X509TrustManager by platform {}).build(), port) }
    assertEquals(expected.replace("localhost ", ""), failures())  // it is not told the server's name
    failures(clear = true)
    val silent = object : X509TrustManager by platform {
      override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
    }
    assertThrows(IOException::class.java) { get(client(silent).build(), port) }
    assertEquals(expected.replace("localhost ", ""), failures())  // nor is it known for a store of the app's own
  }

  @Test
  fun aStoreOfTheAppsOwn() {
    val port = serve(GOOD)
    assertThrows(IOException::class.java) { get(client(trusting(cert(OTHER))).build(), port) }
    assertEquals(expected.replace("trusted:", "trusted by the app's own trust manager:"), failures())
  }

  /** What the app lets in is no failure, though the platform would have refused it. */
  @Test
  fun anAuthorityTheAppTrusts() {
    val port = serve(GOOD)
    val platform = trusting(null)
    assertEquals("ok", get(client(trusting(cert(CA))).build(), port))
    val own = object : X509TrustManager by platform {
      override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
        try {
          platform.checkServerTrusted(chain, authType)
        } catch (_: CertificateException) {
          trusting(cert(CA)).checkServerTrusted(chain, authType)
        }
      }
    }
    assertEquals("ok", get(client(own).build(), port))
    assertEquals("0 failed", failures())
  }

  /** An expired certificate, one for another name, a pin and a rule of the app's are not a missing authority. */
  @Test
  fun refusedForSomethingElse() {
    val trust = client(trusting(cert(CA))).build()
    assertThrows(IOException::class.java) { get(trust, serve(EXPIRED)) }
    stop()
    assertThrows(IOException::class.java) { get(trust, serve(EXPIRED, OTHER, CROSS)) }  // out of order, and the authority's own is not trusted
    stop()
    assertThrows(SSLPeerUnverifiedException::class.java) { get(trust, serve(OTHER)) }
    stop()
    val port = serve(GOOD)
    val pinned = trust.newBuilder().certificatePinner(CertificatePinner.Builder().add("localhost", "sha256/AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=").build()).build()
    assertThrows(SSLPeerUnverifiedException::class.java) { get(pinned, port) }
    val platform = trusting(null)
    val never = object : X509TrustManager by platform {
      override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) = throw CertificateException("not this one")
    }
    assertThrows(IOException::class.java) { get(client(never).build(), port) }
    assertEquals("0 failed", failures())
  }

  /** A default the app sets is the one it gets, by reflection too (first: what an app sets by a call is remembered). */
  @Test
  fun defaultsTheAppSets() {
    val port = serve(GOOD)
    val own = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trusting(cert(CA))), null) }
    for (reflected in listOf(true, false)) {
      val before = HttpsURLConnection.getDefaultSSLSocketFactory()
      val factory = own.socketFactory
      setDefaultFactory(factory, reflected)
      try {
        assertEquals(200, (URL("https://localhost:$port/").openConnection() as HttpURLConnection).responseCode)
        assertSame(factory, HttpsURLConnection.getDefaultSSLSocketFactory())
        assertSame(factory, HttpsURLConnection::class.java.getMethod("getDefaultSSLSocketFactory").invoke(null))
      } finally {
        setDefaultFactory(before, reflected)
      }
      val default = SSLContext.getDefault()
      assertEquals("Default", default.protocol)
      setDefaultContext(own, reflected)
      try {
        assertSame(own, SSLContext.getDefault())
        assertSame(own, SSLContext::class.java.getMethod("getDefault").invoke(null))
        (SSLSocketFactory.getDefault() as SSLSocketFactory).createSocket(Socket("127.0.0.1", port), "localhost", port, true)
          .use { (it as SSLSocket).startHandshake() }
      } finally {
        setDefaultContext(default, reflected)
      }
    }
    assertEquals("0 failed", failures())
  }

  private fun setDefaultFactory(f: SSLSocketFactory, reflected: Boolean) {
    if (reflected) HttpsURLConnection::class.java.getMethod("setDefaultSSLSocketFactory", SSLSocketFactory::class.java).invoke(null, f)
    else HttpsURLConnection.setDefaultSSLSocketFactory(f)
  }

  private fun setDefaultContext(c: SSLContext, reflected: Boolean) {
    if (reflected) SSLContext::class.java.getMethod("setDefault", SSLContext::class.java).invoke(null, c)
    else SSLContext.setDefault(c)
  }

  private companion object {
    /** The certificates' key, which is nobody else's. */
    const val KEY = "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg7OWLt99JZWdh5/IW1T8yiGM8kA1HdnIiBVWGy/FnlB+hRANCAARQU41F/kv4Ki57uwb1HsCQ6Vvj2xNYxKZ5/R6GEItA/wyYgceptVdoxQgqtGUoVg+O69M+Ke6mjCyvz7YcTjCk"
    /** The authority. */
    const val CA = """
-----BEGIN CERTIFICATE-----
MIIBYjCCAQigAwIBAgIBATAKBggqhkjOPQQDAjAvMRYwFAYDVQQDDA1UZXN0IFBy
b3h5IENBMRUwEwYDVQQKDAxhcGtzaW0gdGVzdHMwIBcNMjAwMTAxMDAwMDAwWhgP
MjEyMDAxMDEwMDAwMDBaMC8xFjAUBgNVBAMMDVRlc3QgUHJveHkgQ0ExFTATBgNV
BAoMDGFwa3NpbSB0ZXN0czBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABE25DWHm
99KG/mFn6IfpzBVduWBME2bt2va1fNBVaR5bqmU0c51zhVhdPISfqZiBENgaH4Se
U4HCmJ06iIs6qZajEzARMA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDSAAw
RQIhAO/N5PLnsYKomqbeTsWiLSvf4XVr5L7bv6y1p+WOWJbPAiBAVIGDP6WMZKD9
DyMNs9OxLfr4+9y0FpHQUOPUsJQ11Q==
-----END CERTIFICATE-----
"""
    /** For localhost, as EXPIRED, which ended in 2021. */
    const val GOOD = """
-----BEGIN CERTIFICATE-----
MIIBUjCB+KADAgECAgECMAoGCCqGSM49BAMCMC8xFjAUBgNVBAMMDVRlc3QgUHJv
eHkgQ0ExFTATBgNVBAoMDGFwa3NpbSB0ZXN0czAgFw0yMDAxMDEwMDAwMDBaGA8y
MTIwMDEwMTAwMDAwMFowFDESMBAGA1UEAwwJbG9jYWxob3N0MFkwEwYHKoZIzj0C
AQYIKoZIzj0DAQcDQgAEUFONRf5L+Coue7sG9R7AkOlb49sTWMSmef0ehhCLQP8M
mIHHqbVXaMUIKrRlKFYPjuvTPinupowsr8+2HE4wpKMeMBwwGgYDVR0RBBMwEYIJ
bG9jYWxob3N0hwR/AAABMAoGCCqGSM49BAMCA0kAMEYCIQCfcirdqH2IPloFee4u
3BF6/07GL2Kn1+hZxsdIm5e+2AIhAJ/Ys71qYYBTv3gQbQ2NE3SL9/mZ4h3Za5Wz
eToSiX5u
-----END CERTIFICATE-----
"""
    const val EXPIRED = """
-----BEGIN CERTIFICATE-----
MIIBTzCB9qADAgECAgEDMAoGCCqGSM49BAMCMC8xFjAUBgNVBAMMDVRlc3QgUHJv
eHkgQ0ExFTATBgNVBAoMDGFwa3NpbSB0ZXN0czAeFw0yMDAxMDEwMDAwMDBaFw0y
MTAxMDEwMDAwMDBaMBQxEjAQBgNVBAMMCWxvY2FsaG9zdDBZMBMGByqGSM49AgEG
CCqGSM49AwEHA0IABFBTjUX+S/gqLnu7BvUewJDpW+PbE1jEpnn9HoYQi0D/DJiB
x6m1V2jFCCq0ZShWD47r0z4p7qaMLK/PthxOMKSjHjAcMBoGA1UdEQQTMBGCCWxv
Y2FsaG9zdIcEfwAAATAKBggqhkjOPQQDAgNIADBFAiArv3jYTJVS8e9/+8FXWTXe
avNX4Sr19sy/ytCeIgP/MAIhAPtm6ArmX8jvzmOwB5zmvqAmCKGdKi1IZp/cUE72
aD2S
-----END CERTIFICATE-----
"""
    /** For other.test. */
    const val OTHER = """
-----BEGIN CERTIFICATE-----
MIIBTjCB9KADAgECAgEEMAoGCCqGSM49BAMCMC8xFjAUBgNVBAMMDVRlc3QgUHJv
eHkgQ0ExFTATBgNVBAoMDGFwa3NpbSB0ZXN0czAgFw0yMDAxMDEwMDAwMDBaGA8y
MTIwMDEwMTAwMDAwMFowFTETMBEGA1UEAwwKb3RoZXIudGVzdDBZMBMGByqGSM49
AgEGCCqGSM49AwEHA0IABFBTjUX+S/gqLnu7BvUewJDpW+PbE1jEpnn9HoYQi0D/
DJiBx6m1V2jFCCq0ZShWD47r0z4p7qaMLK/PthxOMKSjGTAXMBUGA1UdEQQOMAyC
Cm90aGVyLnRlc3QwCgYIKoZIzj0EAwIDSQAwRgIhALuJbaUeV19aIh8ApMii75s/
YpIp5AZURW0vxqrls3O1AiEAlmI8v7ME4f5RoDIIci4FGK4QjaLpJjf24qgAPtrc
UMI=
-----END CERTIFICATE-----
"""
    /** The authority's name again, signed by "Retired CA". */
    const val CROSS = """
-----BEGIN CERTIFICATE-----
MIIBRzCB7qADAgECAgEFMAoGCCqGSM49BAMCMBUxEzARBgNVBAMMClJldGlyZWQg
Q0EwIBcNMjAwMTAxMDAwMDAwWhgPMjEyMDAxMDEwMDAwMDBaMC8xFjAUBgNVBAMM
DVRlc3QgUHJveHkgQ0ExFTATBgNVBAoMDGFwa3NpbSB0ZXN0czBZMBMGByqGSM49
AgEGCCqGSM49AwEHA0IABOlZG1YpLdNwmhTI7xO+kA1a/D4Dh9kRvveVlqGRTYpK
6knnJPDPRK0+vuh/W37N/VM+w3c+cxLdKfWrRUs/TBGjEzARMA8GA1UdEwEB/wQF
MAMBAf8wCgYIKoZIzj0EAwIDSAAwRQIhAKc0odoVV0GUp6K9DSp5J8LRLxf/NY9W
T5Crf94X0ERNAiBQSS0gT5M/fEOAqUHix3L0LJLyO+jpUfkuupfWOSuvhw==
-----END CERTIFICATE-----
"""
  }
}
