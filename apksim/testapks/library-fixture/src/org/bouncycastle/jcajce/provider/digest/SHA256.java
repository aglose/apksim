package org.bouncycastle.jcajce.provider.digest;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/** The app's own class of a name the runtime's Bouncy Castle also has; BouncyCastleProvider registers it by name. */
public final class SHA256 {
  private SHA256() {}

  /** Not SHA-256: answers a marker, so the caller can tell whose class ran. */
  public static final class Digest extends MessageDigest {
    public Digest() {
      super("SHA256");
    }

    @Override protected void engineUpdate(byte b) {}

    @Override protected void engineUpdate(byte[] b, int off, int len) {}

    @Override protected void engineReset() {}

    @Override protected byte[] engineDigest() {
      return "app-digest".getBytes(StandardCharsets.UTF_8);
    }
  }
}
