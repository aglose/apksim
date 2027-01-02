package dev.apksim.art;

import java.security.*;
import java.security.spec.AlgorithmParameterSpec;
import java.util.Arrays;
import java.util.List;
import javax.crypto.*;
import javax.crypto.spec.*;

/**
 * PKCS #5 v1.5's password based ciphers ("PBEWithMD5AndDES") as Bouncy Castle has them on a phone: a salt of any length,
 * where the JDK's own take 8 bytes only, and with SHA-1, MD2 and RC2 too.
 */
final class PasswordCiphers extends Provider {
  private static final PasswordCiphers ALL = new PasswordCiphers();

  private PasswordCiphers() {
    super("BC", "1.0", "Password based ciphers");
    for (String hash : new String[]{"MD2", "MD5", "SHA1"}) for (String block : new String[]{"DES", "RC2"}) {
      String name = "PBEWith" + hash + "And" + block;
      putService(new Service(this, "Cipher", name, Scheme.class.getName(), null, null) {
        @Override public Object newInstance(Object parameter) { return new Scheme(hash, block); }
        @Override public boolean supportsParameter(Object parameter) { return true; }
      });
      putService(new Service(this, "SecretKeyFactory", name, Keys.class.getName(), null, null) {
        // What a password is as a key doesn't depend on the scheme.
        @Override public Object newInstance(Object parameter) { return new Keys(name); }
      });
    }
  }

  /** This provider where it has the algorithm a cipher or a key factory was asked for, else null. */
  static Provider of(String type, String transformation) {
    int slash = transformation.indexOf('/');
    return ALL.getService(type, slash < 0 ? transformation : transformation.substring(0, slash)) == null ? null : ALL;
  }

  private record Password(String algorithm, byte[] bytes) implements SecretKey {
    @Override public String getAlgorithm() { return algorithm; }
    @Override public String getFormat() { return "RAW"; }
    @Override public byte[] getEncoded() { return bytes.clone(); }
  }

  private static final class Keys extends SecretKeyFactorySpi {
    private final String name;
    Keys(String name) { this.name = name; }
    @Override protected SecretKey engineGenerateSecret(java.security.spec.KeySpec spec) throws java.security.spec.InvalidKeySpecException {
      if (!(spec instanceof PBEKeySpec password)) throw new java.security.spec.InvalidKeySpecException("Invalid KeySpec");
      char[] text = password.getPassword();
      byte[] bytes = new byte[text.length];
      for (int i = 0; i < text.length; i++) bytes[i] = (byte) text[i];
      return new Password(name, bytes);
    }
    @Override protected java.security.spec.KeySpec engineGetKeySpec(SecretKey key, Class<?> type) throws java.security.spec.InvalidKeySpecException {
      if (type == null || !type.isAssignableFrom(PBEKeySpec.class)) throw new java.security.spec.InvalidKeySpecException("Invalid KeySpec");
      byte[] bytes = key.getEncoded();
      char[] text = new char[bytes.length];
      for (int i = 0; i < text.length; i++) text[i] = (char) (bytes[i] & 0xff);
      return new PBEKeySpec(text);
    }
    @Override protected SecretKey engineTranslateKey(SecretKey key) { return new Password(name, key.getEncoded()); }
  }

  /** The key and the first block come from the password and the salt, hashed as often as asked. */
  private static final class Scheme extends CipherSpi {
    private final String hash, block;
    private Cipher cipher;
    private PBEParameterSpec parameters;

    Scheme(String hash, String block) { this.hash = hash; this.block = block; }

    @Override protected void engineSetMode(String mode) throws NoSuchAlgorithmException {
      if (!mode.equalsIgnoreCase("CBC")) throw new NoSuchAlgorithmException("can't support mode " + mode);
    }
    @Override protected void engineSetPadding(String padding) throws NoSuchPaddingException {
      if (!padding.matches("(?i)PKCS[57]Padding")) throw new NoSuchPaddingException("Padding " + padding + " unknown.");
    }
    @Override protected int engineGetBlockSize() { return 8; }
    @Override protected int engineGetOutputSize(int length) { return cipher.getOutputSize(length); }
    @Override protected byte[] engineGetIV() { return cipher == null ? null : cipher.getIV(); }
    @Override protected int engineGetKeySize(Key key) { return block.equals("DES") ? 56 : 64; }
    @Override protected AlgorithmParameters engineGetParameters() {
      try {
        AlgorithmParameters made = AlgorithmParameters.getInstance("PBEWithMD5AndDES");
        made.init(parameters);
        return made;
      } catch (GeneralSecurityException e) { throw new ProviderException(e); }
    }

    @Override protected void engineInit(int mode, Key key, SecureRandom random) throws InvalidKeyException {
      if (mode == Cipher.DECRYPT_MODE || mode == Cipher.UNWRAP_MODE) throw new InvalidKeyException("PBE requires PBE parameters to be set.");
      byte[] salt = new byte[8];
      (random == null ? new SecureRandom() : random).nextBytes(salt);
      try { engineInit(mode, key, new PBEParameterSpec(salt, 1024), random); }
      catch (InvalidAlgorithmParameterException e) { throw new InvalidKeyException(e); }
    }
    @Override protected void engineInit(int mode, Key key, AlgorithmParameters p, SecureRandom random)
        throws InvalidKeyException, InvalidAlgorithmParameterException {
      if (p == null) { engineInit(mode, key, random); return; }
      try { engineInit(mode, key, p.getParameterSpec(PBEParameterSpec.class), random); }
      catch (java.security.spec.InvalidParameterSpecException e) { throw new InvalidAlgorithmParameterException(e); }
    }
    @Override protected void engineInit(int mode, Key key, AlgorithmParameterSpec spec, SecureRandom random)
        throws InvalidKeyException, InvalidAlgorithmParameterException {
      if (spec == null) { engineInit(mode, key, random); return; }
      if (!(spec instanceof PBEParameterSpec p)) throw new InvalidAlgorithmParameterException("PBE requires PBE parameters to be set.");
      byte[] password = key.getEncoded();
      if (password == null) throw new InvalidKeyException("PBE requires a password");
      try {
        MessageDigest digest = MessageDigest.getInstance(hash);
        digest.update(password);
        byte[] made = digest.digest(p.getSalt());
        for (int i = 1; i < p.getIterationCount(); i++) made = digest.digest(made);
        byte[] first = Arrays.copyOfRange(made, 8, 16);
        cipher = Cipher.getInstance(block + "/CBC/PKCS5Padding");
        cipher.init(mode, new SecretKeySpec(made, 0, 8, block), block.equals("DES") ? new IvParameterSpec(first) : new RC2ParameterSpec(64, first));
        parameters = p;
      } catch (NoSuchAlgorithmException | NoSuchPaddingException e) { throw new ProviderException(e); }
    }

    @Override protected byte[] engineUpdate(byte[] in, int at, int length) { return cipher.update(in, at, length); }
    @Override protected int engineUpdate(byte[] in, int at, int length, byte[] out, int to) throws ShortBufferException {
      return cipher.update(in, at, length, out, to);
    }
    @Override protected byte[] engineDoFinal(byte[] in, int at, int length) throws IllegalBlockSizeException, BadPaddingException {
      return in == null ? cipher.doFinal() : cipher.doFinal(in, at, length);
    }
    @Override protected int engineDoFinal(byte[] in, int at, int length, byte[] out, int to)
        throws ShortBufferException, IllegalBlockSizeException, BadPaddingException {
      return in == null ? cipher.doFinal(out, to) : cipher.doFinal(in, at, length, out, to);
    }
    @Override protected byte[] engineWrap(Key key) throws IllegalBlockSizeException, InvalidKeyException { return cipher.wrap(key); }
    @Override protected Key engineUnwrap(byte[] wrapped, String algorithm, int type) throws InvalidKeyException, NoSuchAlgorithmException {
      return cipher.unwrap(wrapped, algorithm, type);
    }
  }
}
