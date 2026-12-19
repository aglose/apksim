package dev.apksim.composeapp

import android.net.http.X509TrustManagerExtensions
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.ByteArrayInputStream
import java.io.IOException
import java.security.KeyStore
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * X509TrustManagerExtensions wraps the platform's default trust manager, as code that checks a server's certificate
 * for a host (certificate pinning) does, and returns the chain it validated, ending in the trust anchor. The trust
 * store is a test CA in a key store of the default type; the certificates are valid from 2020 to 2120.
 */
@RunWith(AndroidJUnit4::class)
class TrustManagerExtensionsTest {
  private fun cert(pem: String): X509Certificate =
    CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(pem.trimIndent().toByteArray()))
      as X509Certificate

  private fun defaultTrustManager(anchor: X509Certificate): X509TrustManager {
    val store = KeyStore.getInstance(KeyStore.getDefaultType())
    store.load(null, null)
    store.setCertificateEntry("ca", anchor)
    val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
    factory.init(store)
    return factory.trustManagers.filterIsInstance<X509TrustManager>().single()
  }

  @Test
  fun wrapsTheDefaultTrustManagerAndReturnsTheChainToItsAnchor() {
    val ca = cert(CA)
    val leaf = cert(LEAF)
    val extensions = X509TrustManagerExtensions(defaultTrustManager(ca))

    val chain = extensions.checkServerTrusted(arrayOf(leaf), "RSA", "test.example")
    assertEquals(listOf(leaf, ca), chain)
    // A chain that already ends in the anchor comes back as it is.
    assertEquals(listOf(leaf, ca), extensions.checkServerTrusted(arrayOf(leaf, ca), "RSA", "test.example"))

    assertFalse(extensions.isUserAddedCertificate(ca))
    assertTrue(extensions.isSameTrustConfiguration("test.example", "other.example"))
  }

  @Test
  fun acceptsGenericTlsAuthTypeForDefaultTrustManager() {
    val ca = cert(CA)
    val leaf = cert(LEAF)
    val extensions = X509TrustManagerExtensions(defaultTrustManager(ca))

    assertEquals(listOf(leaf, ca), extensions.checkServerTrusted(arrayOf(leaf), "TLS", "test.example"))
  }

  @Test
  fun rejectsAnUntrustedChainWithGenericTlsAuthType() {
    val extensions = X509TrustManagerExtensions(defaultTrustManager(cert(CA)))
    assertThrows(CertificateException::class.java) {
      extensions.checkServerTrusted(arrayOf(cert(ROGUE)), "TLS", "test.example")
    }
  }

  @Test
  fun rejectsAnUntrustedChain() {
    val extensions = X509TrustManagerExtensions(defaultTrustManager(cert(CA)))
    assertThrows(CertificateException::class.java) {
      extensions.checkServerTrusted(arrayOf(cert(ROGUE)), "RSA", "test.example")
    }
  }

  @Test
  fun rejectsANullTrustManager() {
    // As on a device: the framework's constructor asks the trust manager for its class.
    assertThrows(NullPointerException::class.java) { X509TrustManagerExtensions(null) }
  }

  @Test
  fun callsATrustManagersOwnHostOverload() {
    val leaf = cert(LEAF)
    val pinned = listOf(leaf)
    val tm = HostAwareTrustManager { _, host -> if (host == "test.example") pinned else listOf() }
    val extensions = X509TrustManagerExtensions(tm)
    // Its own result comes back as it returned it, and the host reaches it.
    assertSame(pinned, extensions.checkServerTrusted(arrayOf(leaf), "RSA", "test.example"))
    assertEquals(listOf<X509Certificate>(), extensions.checkServerTrusted(arrayOf(leaf), "RSA", "other.example"))
    assertEquals(0, tm.twoArgumentChecks)
    assertFalse(extensions.isSameTrustConfiguration("test.example", "other.example"))
    assertTrue(extensions.isSameTrustConfiguration("test.example", "test.example"))
  }

  @Test
  fun passesOnTheExceptionsOfATrustManagersOwnOverload() {
    val leaf = cert(LEAF)
    val certificate = CertificateException("pin mismatch")
    val runtime = IllegalStateException("broken")
    val checked = IOException("checked")
    fun extensions(e: Exception) = X509TrustManagerExtensions(HostAwareTrustManager { _, _ -> throw e })
    assertSame(certificate, assertThrows(CertificateException::class.java) {
      extensions(certificate).checkServerTrusted(arrayOf(leaf), "RSA", "test.example")
    })
    assertSame(runtime, assertThrows(IllegalStateException::class.java) {
      extensions(runtime).checkServerTrusted(arrayOf(leaf), "RSA", "test.example")
    })
    // Any other exception comes wrapped in a CertificateException, as the framework wraps it.
    assertSame(checked, assertThrows(CertificateException::class.java) {
      extensions(checked).checkServerTrusted(arrayOf(leaf), "RSA", "test.example")
    }.cause)
  }

  @Test
  fun callsATrustManagersOwnOcspOverload() {
    assumeTrue("checkServerTrusted with OCSP and SCT data is API 36", Build.VERSION.SDK_INT >= 36)
    val leaf = cert(LEAF)
    val viaOcsp = listOf(leaf, cert(CA))
    val tm = HostAwareTrustManager(viaOcsp) { _, _ -> listOf(leaf) }
    val ocsp = byteArrayOf(1)
    val sct = byteArrayOf(2)
    assertSame(viaOcsp, X509TrustManagerExtensions(tm).checkServerTrusted(arrayOf(leaf), ocsp, sct, "RSA", "test.example"))
    assertSame(ocsp, tm.ocspData)
    assertSame(sct, tm.tlsSctData)
    // Without its own OCSP overload, a trust manager's host overload answers.
    val hostOnly = HostAwareTrustManager(viaOcsp) { _, _ -> listOf(leaf) }
    assertEquals(listOf(leaf), X509TrustManagerExtensions(HostOnly(hostOnly)).checkServerTrusted(arrayOf(leaf), ocsp, sct, "RSA", "test.example"))
  }

  /**
   * An app's own trust manager with the overloads the framework looks for. Private, as an app's often is: on a
   * device the framework calls its public methods through reflection whatever the class's own access.
   */
  private class HostAwareTrustManager(
    val ocspResult: List<X509Certificate> = listOf(),
    val check: (Array<X509Certificate>, String) -> List<X509Certificate>,
  ) : X509TrustManager {
    var twoArgumentChecks = 0
    var ocspData: ByteArray? = null
    var tlsSctData: ByteArray? = null

    override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) = Unit
    override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
      twoArgumentChecks++
    }
    override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()

    fun checkServerTrusted(chain: Array<X509Certificate>, authType: String, host: String): List<X509Certificate> =
      check(chain, host)

    fun checkServerTrusted(
      chain: Array<X509Certificate>, ocspData: ByteArray?, tlsSctData: ByteArray?, authType: String, host: String,
    ): List<X509Certificate> {
      this.ocspData = ocspData
      this.tlsSctData = tlsSctData
      return ocspResult
    }

    fun isSameTrustConfiguration(hostname1: String, hostname2: String) = hostname1 == hostname2
  }

  /** A trust manager with only the host overload. */
  private class HostOnly(val inner: HostAwareTrustManager) : X509TrustManager by inner {
    fun checkServerTrusted(chain: Array<X509Certificate>, authType: String, host: String) =
      inner.checkServerTrusted(chain, authType, host)
  }

  private companion object {
    /** CN=apksim test CA, self-signed. */
    const val CA = """
      -----BEGIN CERTIFICATE-----
      MIIDBDCCAeygAwIBAgIUcAhWiw3mepKlFZA/xSimWmSJPTIwDQYJKoZIhvcNAQEL
      BQAwGTEXMBUGA1UEAwwOYXBrc2ltIHRlc3QgQ0EwIBcNMjAwMTAxMDAwMDAwWhgP
      MjEyMDAxMDEwMDAwMDBaMBkxFzAVBgNVBAMMDmFwa3NpbSB0ZXN0IENBMIIBIjAN
      BgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAjLG1XyKbtCId9NAyNtJ+F0GIK234
      GzhgSxZbmfOcCunFJqD2Gguk75IrSSxnaNvybiyX4/gtE4MeaG32j0UwrsFMVK4E
      W0ge0ORb4KgL1VCPgVUUfkHQOcJkTLXv8s7MbeMQclx6HPdrr6yFi7mOhLLX7g9S
      fZEXXuiSJWb8CUtya3IzNb3ohl7D45/W+tSXs+lvZ7A0dd7qr64PZKIdl/K2db83
      pYTh95aJ6uI3mggXlLNHEo2DiN3Prun/WSHwqXDE0PBmRFw97b+ql7dyaVyokEaf
      fzWxqNxrwgXgMei5eAkxn8N2ZT42t2tr+3JwUAuyukVzCCeW80XMZMPHkQIDAQAB
      o0IwQDAdBgNVHQ4EFgQUxtTFQso7jCi+xVVrZa0YZ28liB4wDwYDVR0TAQH/BAUw
      AwEB/zAOBgNVHQ8BAf8EBAMCAQYwDQYJKoZIhvcNAQELBQADggEBAF4MOjjO+XoO
      mEtN6teeg2oyXt4Agqpf1Hj4Sefqcg2M6uNouHZuieOM8GaFsDsohUiGkXooWFab
      M8vh1k8DObiMt0LUA5yirHyyElO75DYhhCKhDrFkRHkzEUGmAnWc3NXSavJKp8M5
      s7S4FeUHePZopCGH2vyu3c4ZlhRheDwQnNiDVI3GKInnzEDa559W4xIoAFUrLA/O
      EUOVIaP5pGZDFsxnfXgntESuDiTkptfJ6gijV256S90RxL/K9ElQFB/D2nxtCIfP
      rGS2lqNbymfzRci0ax3fEckZ2I2X/9t/Re82deKMJARD7HJdMAvqNwb07NahFThW
      ma3ArPU33GQ=
      -----END CERTIFICATE-----
    """

    /** CN=test.example, issued by the test CA (serverAuth). */
    const val LEAF = """
      -----BEGIN CERTIFICATE-----
      MIIDCzCCAfOgAwIBAgIUa1NJFhDf+zEN64mzbgw47XchLoAwDQYJKoZIhvcNAQEL
      BQAwGTEXMBUGA1UEAwwOYXBrc2ltIHRlc3QgQ0EwIBcNMjAwMTAxMDAwMDAwWhgP
      MjEyMDAxMDEwMDAwMDBaMBcxFTATBgNVBAMMDHRlc3QuZXhhbXBsZTCCASIwDQYJ
      KoZIhvcNAQEBBQADggEPADCCAQoCggEBAMTZ7Ccrseby5Dj0ZD/XC8qgdXSlCpts
      AJJrNMlNjgKdhvZ+N4c0xzYPSsupm1O90d68yBoOiPzN1GcoZuBzkPNgXwjHSesC
      AoAExg4q6PA2xYq73r57Wh/t0W7uKSTRIy2BDqN/AmEpiSiwV3DODa9Mt2RyLdmG
      eMrkQv01ucGiXogdNFODX9cEuAI86zweV71iYm0LGq05udD7P/LCSSzSBhosAGyH
      lFcs57oSbyeREFGV0Cd5Hei+njWBoUJlIhMPEgaikCLTSdnLTYOpOz5ZK79b5iui
      Jlw8QpDhRtaIYXi81TvJ8jOOnjgFdDvdfDGrNTrhUd7hKlgYPFHhpzcCAwEAAaNL
      MEkwCQYDVR0TBAIwADAOBgNVHQ8BAf8EBAMCBaAwEwYDVR0lBAwwCgYIKwYBBQUH
      AwEwFwYDVR0RBBAwDoIMdGVzdC5leGFtcGxlMA0GCSqGSIb3DQEBCwUAA4IBAQCB
      PuqiKw/GqumQj5LMprDUFIT5TdCfvp8ezjelFklTNa6LQUAbj7WB9nWMZkZUDPVC
      ZgC92dQKMo7ZMfP9u1jYUdkRPjmN8hPEPFiscyOFIxPNAojC2Lokoz6pcsOR+xyk
      Q40lET7lVYOsBB6a6bcAtpHxggzTF8pE91SlWLY/3JKv7xLCF49HHW2saBMvHBz7
      G4h0HAuFNygy9EA7jL1jzPaHkw7UVK0QxkZjRAoKVuuhvnQLL2Fxmsx4xnahprB2
      JLkzf0Gd3Mb/KAB4SAy5TihJpoanl50Go68x1Xs8/l0F/gqoZIpJFHemf1hXC1Nv
      C2DBm8lJAZ1bDRJpOuS/
      -----END CERTIFICATE-----
    """

    /** CN=test.example, self-signed: no trusted issuer. */
    const val ROGUE = """
      -----BEGIN CERTIFICATE-----
      MIIDCTCCAfGgAwIBAgIUJX9BQFv5u/WPd1o5Yef2RPTVXQswDQYJKoZIhvcNAQEL
      BQAwFzEVMBMGA1UEAwwMdGVzdC5leGFtcGxlMCAXDTIwMDEwMTAwMDAwMFoYDzIx
      MjAwMTAxMDAwMDAwWjAXMRUwEwYDVQQDDAx0ZXN0LmV4YW1wbGUwggEiMA0GCSqG
      SIb3DQEBAQUAA4IBDwAwggEKAoIBAQDmyfXXV3flQS+10mVLCyEO7GsvWyoTWtpz
      Zp4jTcirmBa9kRTn97+5HBoAMOxRcLUop5ZRO8C7RDUQEmzltT8a1WqOrfb3+l0Q
      KiKo0IaCtvoSdnpyHsPO8Hk9lgtYkg+mp0JzAQ4qmIJ+gQjp3Kwi79Ope1ljuwpx
      vjpXaV+GQVlk9T8aiHWQVRU6l0eIG7fb5hkKLGyjPpR21rJmiDA31D3ezOgO1fZ+
      mP/CP8n25mRkR++ZTcD7SecgrtxlFkV1VeredMU0iZCLVnUdpMsFxam9Iji+iWpo
      5Py5fpsGLhikcE/U1AzHy7fuwH4fFWzxkn88WcFpHnvsBoLB0BbVAgMBAAGjSzBJ
      MB0GA1UdDgQWBBQNHpZRRotHQckNYW3syet1UxQuXDAPBgNVHRMBAf8EBTADAQH/
      MBcGA1UdEQQQMA6CDHRlc3QuZXhhbXBsZTANBgkqhkiG9w0BAQsFAAOCAQEAJmkv
      e4HhTiw2Oys+Fp7MpCe1GR3x3FOlrCx4/NC6QaaEMDZhBi5jmvWSGBMxGAZsZfqe
      iXZQJfEcB8wy3PBkT9a8ePNAkURRChcDEzw3Ou5dj/sDut264tJV/zOq7yGf1XhD
      6mOAwEODDdCk9NEub6yx2fvsQy8CFr28BkXQhYGeVTb1mx+p2qU3RlOS7uaeZTld
      IWfPmarrz3+nT8l+Zge8kCViLEKFjvcMXdhRQSKDtp6SxDi9XoSnZZ6bfmMJHPjW
      BcRHUN7ve0UEUGfCY/kQfbRbF1htbfhYXyfKpBi4b4QKTF6Sgq8tt3ysr83e4r0v
      H/JKGmKxhzjdeWX6fg==
      -----END CERTIFICATE-----
    """
  }
}
