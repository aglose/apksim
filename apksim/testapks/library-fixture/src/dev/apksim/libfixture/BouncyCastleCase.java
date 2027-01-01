package dev.apksim.libfixture;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.Provider;
import java.security.Security;
import javax.crypto.spec.SecretKeySpec;
import org.bouncycastle.jce.provider.BouncyCastleProvider;

/**
 * An app that brings its own Bouncy Castle and puts it in the place of the platform's "BC" provider, as apps do at
 * startup. On a device the platform's is com.android.org.bouncycastle, so the two never meet: the platform's BC works
 * first (a BKS keystore), and is not the app's class, and then every class the app's provider names is the app's. First
 * in the list, it also answers whoever asks for a SHA-256 without naming a provider: apksim hashes classes as it loads
 * them, and must not ask the app for that.
 */
final class BouncyCastleCase {
  private BouncyCastleCase() {}

  static String run() throws Exception {
    char[] password = "secret".toCharArray();
    KeyStore written = KeyStore.getInstance("BKS");
    written.load(null, password);
    written.setKeyEntry("k", new SecretKeySpec(new byte[16], "AES"), password, null);
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    written.store(bytes, password);
    KeyStore read = KeyStore.getInstance("BKS");
    read.load(new ByteArrayInputStream(bytes.toByteArray()), password);
    if (read.getKey("k", password) == null) throw new IllegalStateException("libfixture: BKS lost its key");
    Provider platform = read.getProvider();

    // apksim's, not a device's: what keeps an app's own copy from testing every RSA modulus it reads for primality,
    // 6 s of the first TLS setup (SimRunner).
    if (!"0".equals(System.getProperty("org.bouncycastle.rsa.max_mr_tests"))) {
      throw new IllegalStateException("libfixture: org.bouncycastle.rsa.max_mr_tests is not set for the app's copy");
    }

    Provider own = new BouncyCastleProvider("the app's own", 1);
    Security.removeProvider(BouncyCastleProvider.PROVIDER_NAME);
    Security.insertProviderAt(own, 1);
    MessageDigest digest = MessageDigest.getInstance("SHA-256");
    String got = new String(digest.digest(new byte[] {1}), StandardCharsets.UTF_8);
    if (digest.getProvider() != own || !"app-digest".equals(got)) {
      throw new IllegalStateException("libfixture: SHA-256 came from " + digest.getProvider().getClass().getName());
    }
    if (platform.getClass().getName().startsWith("org.bouncycastle.")) {
      throw new IllegalStateException("libfixture: the platform's BC is " + platform.getClass().getName());
    }
    return got;
  }
}
