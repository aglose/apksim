package dev.apksim.art;

import java.security.*;
import java.security.spec.AlgorithmParameterSpec;
import java.util.Arrays;
import java.util.List;
import javax.crypto.*;
import javax.crypto.interfaces.PBEKey;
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
        @Override public Object newInstance(Object parameter) { return new Keys(hash, block); }
      });
    }
  }

  /** This provider where it has the algorithm a cipher or a key factory was asked for, else null. */
  static Provider of(String type, String transformation) {
    int slash = transformation.indexOf('/');
    return ALL.getService(type, slash < 0 ? transformation : transformation.substring(0, slash)) == null ? null : ALL;
  }

  /** The password's BYTES, and the SALT and COUNT that may come with it, which a cipher then uses; without them SALT is null. */
  private record Password(String hash, String block, byte[] bytes, byte[] salt, int count) implements PBEKey {
    @Override public String getAlgorithm() { return "PBEWith" + hash + "And" + block; }
    @Override public String getFormat() { return "RAW"; }
    @Override public char[] getPassword() {
      char[] text = new char[bytes.length];
      for (int i = 0; i < text.length; i++) text[i] = (char) (bytes[i] & 0xff);
      return text;
    }
    @Override public byte[] getSalt() { return salt == null ? null : salt.clone(); }
    @Override public int getIterationCount() { return count; }
    /** The cipher's key where the salt is known, else the password. */
    @Override public byte[] getEncoded() {
      if (salt == null) return bytes.clone();
      byte[] key = Arrays.copyOf(derive(hash, bytes, salt, count), 8);
      if (block.equals("DES")) for (int i = 0; i < 8; i++) key[i] = (byte) (key[i] & 0xfe | Integer.bitCount(key[i] & 0xfe) + 1 & 1); // odd parity
      return key;
    }
  }

  private static byte[] derive(String hash, byte[] password, byte[] salt, int count) {
    try {
      MessageDigest digest = MessageDigest.getInstance(hash);
      digest.update(password);
      byte[] made = digest.digest(salt);
      for (int i = 1; i < count; i++) made = digest.digest(made);
      return made;
    } catch (NoSuchAlgorithmException e) { throw new ProviderException(e); }
  }

  private static final class Keys extends SecretKeyFactorySpi {
    private final String hash, block;
    Keys(String hash, String block) { this.hash = hash; this.block = block; }
    @Override protected SecretKey engineGenerateSecret(java.security.spec.KeySpec spec) throws java.security.spec.InvalidKeySpecException {
      if (!(spec instanceof PBEKeySpec password)) throw new java.security.spec.InvalidKeySpecException("Invalid KeySpec");
      char[] text = password.getPassword();
      byte[] bytes = new byte[text.length];
      for (int i = 0; i < text.length; i++) bytes[i] = (byte) text[i];
      return new Password(hash, block, bytes, password.getSalt(), password.getIterationCount());
    }
    @Override protected java.security.spec.KeySpec engineGetKeySpec(SecretKey key, Class<?> type) throws java.security.spec.InvalidKeySpecException {
      if (type == null || !type.isAssignableFrom(PBEKeySpec.class)) throw new java.security.spec.InvalidKeySpecException("Invalid KeySpec");
      if (!(key instanceof PBEKey p)) throw new java.security.spec.InvalidKeySpecException("Invalid KeySpec");
      return p.getSalt() == null ? new PBEKeySpec(p.getPassword()) : new PBEKeySpec(p.getPassword(), p.getSalt(), p.getIterationCount());
    }
    @Override protected SecretKey engineTranslateKey(SecretKey key) { return key instanceof PBEKey ? key : new Password(hash, block, key.getEncoded(), null, 0); }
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
      try { engineInit(mode, key, (AlgorithmParameterSpec) null, random); }
      catch (InvalidAlgorithmParameterException e) { throw new InvalidKeyException(e.getMessage()); }
    }
    @Override protected void engineInit(int mode, Key key, AlgorithmParameters p, SecureRandom random)
        throws InvalidKeyException, InvalidAlgorithmParameterException {
      if (p == null) { engineInit(mode, key, random); return; }
      try { engineInit(mode, key, p.getParameterSpec(PBEParameterSpec.class), random); }
      catch (java.security.spec.InvalidParameterSpecException e) { throw new InvalidAlgorithmParameterException(e); }
    }
    @Override protected void engineInit(int mode, Key key, AlgorithmParameterSpec spec, SecureRandom random)
        throws InvalidKeyException, InvalidAlgorithmParameterException {
      // A salt that came with the key goes before the one given here.
      PBEParameterSpec p = key instanceof Password own && own.salt != null ? new PBEParameterSpec(own.salt, own.count)
          : spec instanceof PBEParameterSpec given ? given : null;
      if (p == null) throw new InvalidAlgorithmParameterException("PBE requires PBE parameters to be set.");
      byte[] password = key instanceof Password own ? own.bytes : key.getEncoded();
      if (password == null) throw new InvalidKeyException("PBE requires a password");
      try {
        byte[] made = derive(hash, password, p.getSalt(), p.getIterationCount());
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
