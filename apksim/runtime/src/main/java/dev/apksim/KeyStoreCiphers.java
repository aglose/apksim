package dev.apksim;

import java.security.AlgorithmParameters;
import java.security.InvalidAlgorithmParameterException;
import java.security.InvalidKeyException;
import java.security.Key;
import java.security.NoSuchAlgorithmException;
import java.security.Provider;
import java.security.SecureRandom;
import java.security.Security;
import java.security.spec.AlgorithmParameterSpec;
import javax.crypto.BadPaddingException;
import javax.crypto.Cipher;
import javax.crypto.CipherSpi;
import javax.crypto.IllegalBlockSizeException;
import javax.crypto.NoSuchPaddingException;
import javax.crypto.ShortBufferException;

/**
 * The provider "AndroidKeyStoreBCWorkaround": on a device the ciphers, MACs and signatures for keys of the
 * AndroidKeyStore, which cannot leave it. An app needs its name only when it asks for it
 * ({@code Cipher.getInstance("RSA/ECB/PKCS1Padding", "AndroidKeyStoreBCWorkaround")}, as flutter_secure_storage does
 * to wrap its AES key), and without the provider that threw NoSuchProviderException: one to-do app stayed on a spinner
 * for good.
 *
 * <p>Here the keystore's keys are ordinary ones ({@link SimKeyStore}), so each service is another provider's, under
 * the names the framework's own provider registers (android.security.keystore2.AndroidKeyStoreBCWorkaroundProvider,
 * without its aliases for object identifiers). A request that names no provider goes to the others once it has a key
 * ({@link ByName}). One asked about itself before that (getProvider, getBlockSize), for a name only Bouncy Castle has too
 * (PKCS7Padding, RSA/None, SHA256withRSA/PSS), may be this one's: it comes before Bouncy Castle in a cold launch, after it in
 * a warm one. What it computes is the same. A key that is not the keystore's is refused on a device (InvalidKeyException) and works here.
 */
final class KeyStoreCiphers extends Provider {
  static final String NAME = "AndroidKeyStoreBCWorkaround";

  private static final String[] DIGESTS = {"1", "224", "256", "384", "512"};

  KeyStoreCiphers() {
    super(NAME, "1.0", "apksim: ciphers, MACs and signatures for the test keystore's keys");
    for (String c : new String[] {"AES/ECB/NoPadding", "AES/ECB/PKCS7Padding", "AES/CBC/NoPadding", "AES/CBC/PKCS7Padding", "AES/CTR/NoPadding", "AES/GCM/NoPadding"}) {
      cipher(c, c);
    }
    rsa("NoPadding");
    rsa("PKCS1Padding");
    rsa("OAEPPadding");
    for (String d : DIGESTS) {
      rsa("OAEPWithSHA-" + d + "AndMGF1Padding");
      same("Mac", "HmacSHA" + d);
      same("Signature", "SHA" + d + "withRSA");
      same("Signature", "SHA" + d + "withRSA/PSS");
      same("Signature", "SHA" + d + "withECDSA");
    }
    same("Signature", "MD5withRSA");
    same("Signature", "NONEwithRSA");
    same("Signature", "NONEwithECDSA");
  }

  private void rsa(String padding) {
    cipher("RSA/ECB/" + padding, "RSA/ECB/" + padding);
    cipher("RSA/None/" + padding, "RSA/ECB/" + padding);
  }

  /** The JDK has PKCS7Padding under the name PKCS5Padding: for a 16-byte block they are the same. */
  private void cipher(String name, String transformation) {
    String real = transformation.replace("PKCS7", "PKCS5");
    putService(new ByName("Cipher", name, Delegate.class.getName()) {
      @Override
      public Object newInstance(Object unused) throws NoSuchAlgorithmException {
        return new Delegate(real);
      }
    });
  }

  /** The service the first other provider has under that name. */
  private void same(String type, String algorithm) {
    putService(new ByName(type, algorithm, KeyStoreCiphers.class.getName()) {
      @Override
      public Object newInstance(Object param) throws NoSuchAlgorithmException {
        for (Provider p : Security.getProviders()) {
          Service s = p == KeyStoreCiphers.this ? null : p.getService(type, algorithm);
          if (s != null) return s.newInstance(param);
        }
        throw new NoSuchAlgorithmException(algorithm + " " + type + " not available");
      }
    });
  }

  /**
   * A service for who asks for this provider. A Cipher, Mac or Signature that names none tries every provider that says
   * it supports the key, one after the other: this one says it does not, as the ones it would ask are tried themselves
   * (with a key they all refuse, one of ours was asked to ask them again, and so on: StackOverflowError). A request by
   * name does not ask.
   */
  private abstract class ByName extends Service {
    ByName(String type, String algorithm, String className) {
      super(KeyStoreCiphers.this, type, algorithm, className, null, null);
    }

    @Override
    public boolean supportsParameter(Object key) {
      return false;
    }
  }

  /**
   * A Cipher of another provider's as an implementation: mode and padding are in its transformation already. The first
   * provider that takes the key and parameters is used, as by a Cipher that names none (the JDK's asks that an AES key
   * calls itself AES; Bouncy Castle's, after it, does not), and kept for the next init.
   */
  public static final class Delegate extends CipherSpi {
    private final String transformation;
    private Cipher real;  // before the first init the first provider's, for its block size
    private boolean chosen;

    Delegate(String transformation) throws NoSuchAlgorithmException {
      this.transformation = transformation;
      for (Provider p : Security.getProviders()) {
        if ((real = of(p)) != null) return;
      }
      throw new NoSuchAlgorithmException(transformation + " Cipher not available");
    }

    /** The provider's cipher, or null: it has none, or is this one. */
    private Cipher of(Provider p) {
      if (p instanceof KeyStoreCiphers) return null;
      try {
        return Cipher.getInstance(transformation, p);
      } catch (NoSuchAlgorithmException | NoSuchPaddingException | SecurityException e) {
        return null;
      }
    }

    private interface Init {
      void on(Cipher c) throws InvalidKeyException, InvalidAlgorithmParameterException;
    }

    private void init(Init init) throws InvalidKeyException, InvalidAlgorithmParameterException {
      if (chosen) {
        init.on(real);
        return;
      }
      Exception first = null;
      for (Provider p : Security.getProviders()) {
        Cipher c = of(p);
        if (c == null) continue;
        try {
          init.on(c);
          real = c;
          chosen = true;
          return;
        } catch (InvalidKeyException | InvalidAlgorithmParameterException | RuntimeException e) {
          if (first == null) first = e;
        }
      }
      if (first instanceof InvalidKeyException e) throw e;
      if (first instanceof InvalidAlgorithmParameterException e) throw e;
      if (first instanceof RuntimeException e) throw e;
      throw new InvalidKeyException("No installed provider supports this key");
    }

    @Override
    protected void engineSetMode(String mode) {}

    @Override
    protected void engineSetPadding(String padding) {}

    @Override
    protected int engineGetBlockSize() {
      return real.getBlockSize();
    }

    @Override
    protected int engineGetOutputSize(int inputLen) {
      return real.getOutputSize(inputLen);
    }

    @Override
    protected byte[] engineGetIV() {
      return real.getIV();
    }

    @Override
    protected AlgorithmParameters engineGetParameters() {
      return real.getParameters();
    }

    @Override
    protected void engineInit(int mode, Key key, SecureRandom random) throws InvalidKeyException {
      try {
        init(c -> {
          if (random == null) c.init(mode, key);
          else c.init(mode, key, random);
        });
      } catch (InvalidAlgorithmParameterException e) {
        throw new InvalidKeyException(e);  // (an init with a key alone throws none)
      }
    }

    @Override
    protected void engineInit(int mode, Key key, AlgorithmParameterSpec params, SecureRandom random)
        throws InvalidKeyException, InvalidAlgorithmParameterException {
      init(c -> {
        if (random == null) c.init(mode, key, params);
        else c.init(mode, key, params, random);
      });
    }

    @Override
    protected void engineInit(int mode, Key key, AlgorithmParameters params, SecureRandom random)
        throws InvalidKeyException, InvalidAlgorithmParameterException {
      init(c -> {
        if (random == null) c.init(mode, key, params);
        else c.init(mode, key, params, random);
      });
    }

    @Override
    protected byte[] engineUpdate(byte[] in, int offset, int length) {
      return real.update(in, offset, length);
    }

    @Override
    protected int engineUpdate(byte[] in, int offset, int length, byte[] out, int outOffset) throws ShortBufferException {
      return real.update(in, offset, length, out, outOffset);
    }

    @Override
    protected void engineUpdateAAD(byte[] src, int offset, int len) {
      real.updateAAD(src, offset, len);
    }

    @Override
    protected void engineUpdateAAD(java.nio.ByteBuffer src) {
      real.updateAAD(src);
    }

    @Override
    protected byte[] engineDoFinal(byte[] in, int offset, int length) throws IllegalBlockSizeException, BadPaddingException {
      return in == null ? real.doFinal() : real.doFinal(in, offset, length);
    }

    @Override
    protected int engineDoFinal(byte[] in, int offset, int length, byte[] out, int outOffset)
        throws ShortBufferException, IllegalBlockSizeException, BadPaddingException {
      return in == null ? real.doFinal(out, outOffset) : real.doFinal(in, offset, length, out, outOffset);
    }

    @Override
    protected byte[] engineWrap(Key key) throws IllegalBlockSizeException, InvalidKeyException {
      return real.wrap(key);
    }

    @Override
    protected Key engineUnwrap(byte[] wrapped, String algorithm, int type) throws InvalidKeyException, NoSuchAlgorithmException {
      return real.unwrap(wrapped, algorithm, type);
    }
  }
}
