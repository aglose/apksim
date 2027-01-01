package dev.apksim;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.security.cert.CertPathBuilder;
import java.security.cert.CertStore;
import java.security.cert.CertificateException;
import java.security.cert.CollectionCertStoreParameters;
import java.security.cert.PKIXBuilderParameters;
import java.security.cert.PKIXCertPathBuilderResult;
import java.security.cert.TrustAnchor;
import java.security.cert.X509CertSelector;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import javax.net.ssl.X509TrustManager;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/**
 * android.net.http.X509TrustManagerExtensions over the trust managers an app gets here, the JDK's. The framework's
 * takes Conscrypt's TrustManagerImpl, or any trust manager with a public checkServerTrusted(chain, authType, host),
 * and throws IllegalArgumentException for anything else: here TrustManagerFactory's default trust manager is the
 * JDK's (sun.security.ssl.X509TrustManagerImpl), which has no such overload, so wrapping it, as an app that checks a
 * server's certificate for a host (certificate pinning) does, threw (#815).
 *
 * A trust manager with the host overload (an app's own) is called through it, as on a device. Any other is checked
 * with checkServerTrusted(chain, authType), and the chain that comes back is the one Conscrypt returns: from the leaf
 * to the trust anchor (pinning code hashes every certificate in it, the root included), built with the JDK's PKIX
 * builder over the trust manager's accepted issuers. Not done: no network security config (so the host changes
 * nothing, and every host has the same trust configuration), no OCSP or certificate transparency checks, no user CAs.
 * References only JDK and framework types: this shadow is installed for every app.
 */
@Implements(android.net.http.X509TrustManagerExtensions.class)
public class ShadowSimX509TrustManagerExtensions {
  private X509TrustManager trustManager;
  private Method checkServerTrusted;
  private Method checkServerTrustedOcspAndTlsData;
  private Method isSameTrustConfiguration;

  @Implementation
  protected void __constructor__(X509TrustManager tm) {
    Class<?> type = tm.getClass(); // a null trust manager throws NullPointerException, as on a device
    trustManager = tm;
    checkServerTrusted = method(type, "checkServerTrusted", X509Certificate[].class, String.class, String.class);
    checkServerTrustedOcspAndTlsData = method(type, "checkServerTrusted",
        X509Certificate[].class, byte[].class, byte[].class, String.class, String.class);
    isSameTrustConfiguration = method(type, "isSameTrustConfiguration", String.class, String.class);
  }

  @Implementation
  protected List<X509Certificate> checkServerTrusted(X509Certificate[] chain, String authType, String host)
      throws CertificateException {
    if (checkServerTrusted != null) return invokeCheck(checkServerTrusted, chain, authType, host);
    try {
      trustManager.checkServerTrusted(chain, authType);
    } catch (CertificateException e) {
      if (!trustManager.getClass().getName().equals("sun.security.ssl.X509TrustManagerImpl")
          || !(isUnknownAuthType(e) || isKeyUsageMismatch(e)) || chain == null || chain.length == 0 || chain[0] == null) throw e;
      String mappedAuthType = leafAuthType(chain[0]);
      if (mappedAuthType.equals(authType)) throw e;
      trustManager.checkServerTrusted(chain, mappedAuthType);
    }
    return anchoredChain(chain);
  }

  /** Conscrypt accepts any non-empty authType; the JDK's default trust manager only knows key-exchange names. */
  private static boolean isUnknownAuthType(CertificateException e) {
    String message = e.getMessage();
    return message != null && message.startsWith("Unknown authType:");
  }

  /**
   * Conscrypt does not check the leaf's key usage against authType; the JDK's does, and Chromium names RSA (key
   * encipherment) for every server, which certificates for signing only fail (Cronet: every HTTPS request).
   */
  private static boolean isKeyUsageMismatch(CertificateException e) {
    String message = e.getMessage();
    return message != null && message.startsWith("KeyUsage does not allow");
  }

  /** The authType matching the leaf key's signature algorithm, or UNKNOWN for the JDK's generic signature check. */
  private static String leafAuthType(X509Certificate leaf) {
    String algorithm = leaf.getPublicKey().getAlgorithm();
    if ("EC".equalsIgnoreCase(algorithm) || "ECDSA".equalsIgnoreCase(algorithm)) return "ECDHE_ECDSA";
    if ("RSA".equalsIgnoreCase(algorithm)) {
      // An RSA key can be restricted to key encipherment instead of signing.
      // Ask the same validator for the usage the certificate declares.
      boolean[] usage = leaf.getKeyUsage();
      return usage != null && usage.length > 2 && !usage[0] && usage[2] ? "RSA" : "ECDHE_RSA";
    }
    if ("DSA".equalsIgnoreCase(algorithm)) return "DHE_DSS";
    return "UNKNOWN";
  }

  @Implementation
  protected List<X509Certificate> checkServerTrusted(X509Certificate[] chain, byte[] ocspData, byte[] tlsSctData,
      String authType, String host) throws CertificateException {
    if (checkServerTrustedOcspAndTlsData != null) {
      return invokeCheck(checkServerTrustedOcspAndTlsData, chain, ocspData, tlsSctData, authType, host);
    }
    return checkServerTrusted(chain, authType, host);
  }

  @Implementation
  protected boolean isUserAddedCertificate(X509Certificate cert) {
    return false;
  }

  @Implementation
  protected boolean isSameTrustConfiguration(String hostname1, String hostname2) {
    if (isSameTrustConfiguration == null) return true;
    try {
      return (Boolean) isSameTrustConfiguration.invoke(trustManager, hostname1, hostname2);
    } catch (IllegalAccessException e) {
      throw new RuntimeException("Failed to call isSameTrustConfiguration", e);
    } catch (InvocationTargetException e) {
      if (e.getCause() instanceof RuntimeException r) throw r;
      throw new RuntimeException("isSameTrustConfiguration failed", e.getCause());
    }
  }

  /** The framework's call through a trust manager's own overload, with its exceptions. */
  @SuppressWarnings("unchecked")
  private List<X509Certificate> invokeCheck(Method method, Object... args) throws CertificateException {
    try {
      return (List<X509Certificate>) method.invoke(trustManager, args);
    } catch (IllegalAccessException e) {
      throw new CertificateException("Failed to call checkServerTrusted", e);
    } catch (InvocationTargetException e) {
      if (e.getCause() instanceof CertificateException c) throw c;
      if (e.getCause() instanceof RuntimeException r) throw r;
      throw new CertificateException("checkServerTrusted failed", e.getCause());
    }
  }

  /** The validated chain from the leaf to its trust anchor; the chain as given when no path can be built. */
  private List<X509Certificate> anchoredChain(X509Certificate[] chain) {
    if (chain == null || chain.length == 0) return Collections.emptyList();
    try {
      X509Certificate[] issuers = trustManager.getAcceptedIssuers();
      if (issuers == null || issuers.length == 0) return Collections.unmodifiableList(Arrays.asList(chain));
      Set<TrustAnchor> anchors = new HashSet<>();
      for (X509Certificate issuer : issuers) {
        if (issuer.equals(chain[0])) return List.of(chain[0]); // the leaf itself is trusted
        anchors.add(new TrustAnchor(issuer, null));
      }
      X509CertSelector target = new X509CertSelector();
      target.setCertificate(chain[0]);
      PKIXBuilderParameters params = new PKIXBuilderParameters(anchors, target);
      params.setRevocationEnabled(false); // the trust manager decided; this only finds the path it accepted
      params.addCertStore(CertStore.getInstance("Collection", new CollectionCertStoreParameters(Arrays.asList(chain))));
      PKIXCertPathBuilderResult result = (PKIXCertPathBuilderResult) CertPathBuilder.getInstance("PKIX").build(params);
      List<X509Certificate> path = new ArrayList<>();
      for (var cert : result.getCertPath().getCertificates()) path.add((X509Certificate) cert);
      path.add(result.getTrustAnchor().getTrustedCert());
      return Collections.unmodifiableList(path);
    } catch (Exception e) {
      return Collections.unmodifiableList(Arrays.asList(chain));
    }
  }

  /**
   * A public method of the trust manager's class, callable from here. ART's Method.invoke checks only the method's
   * own access, so on a device the framework calls a public method of a private or anonymous class (an app's own trust
   * manager often is one); the JVM also checks the class's, and refuses: hence setAccessible. App classes are in the
   * unnamed module, so it succeeds; where it cannot, the call fails as before.
   */
  private static Method method(Class<?> type, String name, Class<?>... parameters) {
    Method method;
    try {
      method = type.getMethod(name, parameters);
    } catch (NoSuchMethodException e) {
      return null;
    }
    try {
      method.setAccessible(true);
    } catch (RuntimeException e) { // InaccessibleObjectException, SecurityException
    }
    return method;
  }
}
