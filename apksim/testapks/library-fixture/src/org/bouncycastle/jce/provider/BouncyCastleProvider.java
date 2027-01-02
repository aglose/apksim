package org.bouncycastle.jce.provider;

import java.security.Provider;

/**
 * The app's own Bouncy Castle provider, small but built as the real one is: it names its implementations by strings put
 * together from a package prefix, and they live under class names the runtime's bcprov has too. R8 left its constructor
 * taking (String, int), which the runtime's lacks: taken from the runtime's jar instead, the call in
 * dev.apksim.libfixture.BouncyCastleCase fails with NoSuchMethodError.
 */
public final class BouncyCastleProvider extends Provider {
  public static final String PROVIDER_NAME = "BC";
  private static final String DIGESTS = "org.bouncycastle.jcajce.provider.digest.";

  public BouncyCastleProvider(String info, int digests) {
    super(PROVIDER_NAME, 1.5, info);
    String[] names = {"SHA256"};
    for (int i = 0; i < digests; i++) {
      put("MessageDigest." + names[i], DIGESTS + names[i] + "$Digest");
      put("Alg.Alias.MessageDigest.SHA-256", names[i]);
    }
  }
}
