package dev.apksim;

import java.security.InvalidAlgorithmParameterException;
import java.security.InvalidKeyException;
import java.security.Key;
import java.security.NoSuchAlgorithmException;
import java.security.NoSuchProviderException;
import java.security.SecureRandom;
import java.security.spec.AlgorithmParameterSpec;
import java.util.regex.Pattern;
import javax.crypto.Cipher;
import javax.crypto.NoSuchPaddingException;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Cipher.init, and getInstance of password-based encryption, from app code (MethodTranslator). The JDK's AES/GCM refuses to encrypt again with the key and IV it
 * last encrypted with ("Cannot reuse iv for GCM encryption"); Android's provider lets an app do it. One app keeps a
 * single AES/GCM cipher with a fixed key and IV for everything it writes encrypted (several values at startup), works
 * on its devices, and here threw from the second write on, failing every test that started it. So when the JDK refuses
 * for that reason only, the cipher is first set up with another IV, which is what the JDK compares against, and then
 * as asked. Reusing a GCM key and IV is unsafe, and Android may refuse it too for newer apps; this only matches what
 * the app gets on a device.
 */
public final class Ciphers {
  private Ciphers() {}

  /** PKCS #5 v1.5's schemes ("PBEWithMD5AndDES", also as a transformation), the ones both providers have. */
  private static final Pattern PBES1 =
      Pattern.compile("PBEWith(MD2|MD5|SHA1)And(DES|RC2)(/.*)?", Pattern.CASE_INSENSITIVE);

  /**
   * Bouncy Castle's for {@link #PBES1}, whose salt may have any length: no provider before it has these on Android. The
   * JDK's own comes first here and takes 8 bytes only ("Salt must be 8 bytes long"), so an app that salts with its
   * ANDROID_ID's 16 characters ended at startup. The rest stays the JDK's, whose key stores are made with its own.
   */
  public static Cipher getInstance(String transformation) throws NoSuchAlgorithmException, NoSuchPaddingException {
    if (bouncyCastles(transformation)) {
      try {
        return Cipher.getInstance(transformation, "BC");
      } catch (NoSuchProviderException | NoSuchAlgorithmException e) {
        // The app took the provider away, or it has no such mode: as asked, below.
      }
    }
    return Cipher.getInstance(transformation);
  }

  /** The key's factory: Bouncy Castle's cipher takes the salt with the key of its own factory only. */
  public static SecretKeyFactory secretKeyFactory(String algorithm) throws NoSuchAlgorithmException {
    if (bouncyCastles(algorithm)) {
      try {
        return SecretKeyFactory.getInstance(algorithm, "BC");
      } catch (NoSuchProviderException | NoSuchAlgorithmException e) {
        // As above.
      }
    }
    return SecretKeyFactory.getInstance(algorithm);
  }

  private static boolean bouncyCastles(String name) {
    if (name == null || !name.regionMatches(true, 0, "PBE", 0, 3) || !PBES1.matcher(name).matches()) return false;
    KeyStores.installBouncyCastle();
    return true;
  }

  public static void init(Cipher cipher, int mode, Key key, AlgorithmParameterSpec params)
      throws InvalidKeyException, InvalidAlgorithmParameterException {
    try {
      cipher.init(mode, key, params);
    } catch (InvalidAlgorithmParameterException e) {
      if (!reusedGcmIv(e, mode, params)) throw e;
      cipher.init(mode, key, other((GCMParameterSpec) params));
      cipher.init(mode, key, params);
    }
  }

  public static void init(Cipher cipher, int mode, Key key, AlgorithmParameterSpec params, SecureRandom random)
      throws InvalidKeyException, InvalidAlgorithmParameterException {
    try {
      cipher.init(mode, key, params, random);
    } catch (InvalidAlgorithmParameterException e) {
      if (!reusedGcmIv(e, mode, params)) throw e;
      cipher.init(mode, key, other((GCMParameterSpec) params), random);
      cipher.init(mode, key, params, random);
    }
  }

  private static boolean reusedGcmIv(InvalidAlgorithmParameterException e, int mode, AlgorithmParameterSpec params) {
    return (mode == Cipher.ENCRYPT_MODE || mode == Cipher.WRAP_MODE) && params instanceof GCMParameterSpec
        && e.getMessage() != null && e.getMessage().contains("reuse iv");
  }

  /** A spec like {@code spec} with a different IV of the same length. */
  private static GCMParameterSpec other(GCMParameterSpec spec) {
    byte[] iv = spec.getIV();
    for (int i = 0; i < iv.length; i++) iv[i] = (byte) ~iv[i];
    return new GCMParameterSpec(spec.getTLen(), iv);
  }
}
