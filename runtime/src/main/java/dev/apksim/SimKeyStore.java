package dev.apksim;

import android.security.keystore.KeyGenParameterSpec;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.math.BigInteger;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.InvalidAlgorithmParameterException;
import java.security.Key;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGeneratorSpi;
import java.security.KeyStore;
import java.security.KeyStoreException;
import java.security.KeyStoreSpi;
import java.security.PrivateKey;
import java.security.Provider;
import java.security.PublicKey;
import java.security.SecureRandom;
import java.security.Security;
import java.security.cert.Certificate;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.spec.AlgorithmParameterSpec;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.RSAKeyGenParameterSpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.Base64;
import java.util.Collections;
import java.util.Date;
import java.util.Enumeration;
import java.util.Map;
import java.util.Properties;
import java.util.TreeMap;
import javax.crypto.KeyGeneratorSpi;
import javax.crypto.SecretKey;
import javax.crypto.spec.SecretKeySpec;

/**
 * The Android Keystore, which Robolectric does not have: a JCA provider named "AndroidKeyStore" with its KeyStore,
 * AES/HMAC KeyGenerators and EC/RSA KeyPairGenerators taking a KeyGenParameterSpec. Keys are ordinary JCE keys, so
 * the app's Cipher, Mac and Signature work with them, and they persist in the app's data folder like device keys
 * survive restarts. The provider an app may ask for by name to use them is {@link KeyStoreCiphers}. A test keystore: the keys sit in that file in the clear, and no use restriction (user
 * authentication, purposes) is enforced.
 */
final class SimKeyStore {
  /** In the app's data folder. */
  static final String FILE = "apksim-keystore.properties";

  private static final Map<String, Key> KEYS = new TreeMap<>();
  /** A trusted certificate, or a private key's chain with its own first: a lone {@link KeyCertificate} for a generated pair. */
  private static final Map<String, Certificate[]> CERTS = new TreeMap<>();
  private static Path file;
  private static boolean writable;

  private SimKeyStore() {}

  private static volatile boolean installed;

  /** Before the app runs; the keys are read on first use, from the app's data folder. */
  static void install() {
    if (installed) return;
    synchronized (SimKeyStore.class) {
      if (installed) return;
      if (Security.getProvider("AndroidKeyStore") == null) Security.addProvider(new KeyProvider());
      if (Security.getProvider(KeyStoreCiphers.NAME) == null) Security.addProvider(new KeyStoreCiphers());
      installed = true;
    }
  }

  private static synchronized void ensureLoaded() {
    if (file != null) {
      Object now = shared ? stamp() : loaded;
      // (No file: keys made in attachBaseContext went into a folder that the data slot has replaced since.)
      if (shared && !now.equals(loaded) && !now.equals("none")) reload();
      return;
    }
    file = org.robolectric.RuntimeEnvironment.getApplication().getDataDir().toPath().resolve(FILE);
    if (shared) loaded = stamp();
    load();
  }

  /** Whether other processes of the app have the file too (AppProcesses, before any code of the app's). */
  static volatile boolean shared;
  /** Then, the file as this one last read or wrote it, for another's changes. */
  private static Object loaded;

  private static Object stamp() {
    try {
      var a = Files.readAttributes(file, java.nio.file.attribute.BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
      return java.util.List.of(String.valueOf(a.fileKey()), a.lastModifiedTime(), a.size());  // (each save is a new file)
    } catch (IOException e) {
      return "none";
    }
  }

  private static void reload() {
    loaded = stamp();
    KEYS.clear();
    CERTS.clear();
    load();
  }

  /** Makes a change and saves it, when shared on what the others have saved, one at a time. */
  private static synchronized void change(Runnable r) throws KeyStoreException {
    if (!shared) {
      requireWritable();
      r.run();
      save();
      return;
    }
    ensureLoaded();
    boolean interrupted = Thread.interrupted();  // a FileChannel does not lock for an interrupted thread
    try (var lock = java.nio.channels.FileChannel.open(file.resolveSibling(file.getFileName() + ".lock"),
        java.nio.file.StandardOpenOption.CREATE, java.nio.file.StandardOpenOption.WRITE); var held = lock.lock()) {
      requireWritable();
      r.run();
      save();
      loaded = stamp();
    } catch (IOException e) {
      System.err.println("[apksim] cannot save the keystore: " + e);
      requireWritable();
      r.run();
    } finally {
      if (interrupted) Thread.currentThread().interrupt();
    }
  }

  /** Replaces the backing file and clears cached state; for unit checks on a plain JVM. */
  static synchronized void resetForTest(Path backingFile) {
    KEYS.clear();
    CERTS.clear();
    file = backingFile;
    loaded = null;
    writable = false;
    if (backingFile != null) {
      if (shared) loaded = stamp();
      load();
    }
  }

  // ---------------------------------------------------------------- storage

  private static void load() {
    // A save replaces every alias. Only a known absence or a complete load makes that safe.
    writable = false;
    Properties p = new Properties();
    try {
      if (Files.notExists(file, LinkOption.NOFOLLOW_LINKS)) {
        writable = true;
        return;
      }
      if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException("expected a regular file");
      try (InputStream in = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
        p.load(in);
      }
    } catch (IOException | RuntimeException e) {
      System.err.println("[apksim] keystore file unreadable, writes disabled: " + e);
      return;
    }
    boolean complete = true;
    Base64.Decoder b64 = Base64.getDecoder();
    for (String alias : p.stringPropertyNames()) {
      try {
        // kind:algorithm or certificate type:base64; a private key's public key follows it, then its certificates if it has any
        String[] v = p.getProperty(alias).split(":", 3);
        String[] parts = v[2].split(",");
        byte[] bytes = b64.decode(parts[0]);
        switch (v[0]) {
          case "secret" -> KEYS.put(alias, new SecretKeySpec(bytes, v[1]));
          case "private" -> {
            KeyFactory f = KeyFactory.getInstance(v[1]);
            PrivateKey key = f.generatePrivate(new PKCS8EncodedKeySpec(bytes));
            Certificate[] chain = parts.length > 2 ? new Certificate[parts.length - 2]
                : new Certificate[] {new KeyCertificate(f.generatePublic(new X509EncodedKeySpec(b64.decode(parts[1]))))};
            for (int i = 2; i < parts.length; i++) chain[i - 2] = x509(b64.decode(parts[i]));
            KEYS.put(alias, key);
            CERTS.put(alias, chain);
          }
          case "public" ->
            CERTS.put(alias, new Certificate[] {
                new KeyCertificate(KeyFactory.getInstance(v[1]).generatePublic(new X509EncodedKeySpec(bytes)))});
          case "cert" -> CERTS.put(alias, new Certificate[] {x509(bytes)});
          default -> throw new IllegalArgumentException("unknown entry kind");
        }
      } catch (java.security.GeneralSecurityException | RuntimeException e) {
        complete = false;
        System.err.println("[apksim] keystore entry " + alias + " unreadable, writes disabled: " + e);
      }
    }
    writable = complete;
  }

  /** Under the store lock, before changing the cached entries or saving them directly. */
  private static void requireWritable() throws KeyStoreException {
    ensureLoaded();
    if (!writable) throw new KeyStoreException("Cannot save the keystore after an incomplete load");
  }

  private static synchronized void save() {
    Base64.Encoder b64 = Base64.getEncoder();
    Properties p = new Properties();
    KEYS.forEach((alias, k) -> {
      if (k instanceof SecretKey) p.setProperty(alias, "secret:" + k.getAlgorithm() + ":" + b64.encodeToString(k.getEncoded()));
    });
    try {
      for (Map.Entry<String, Certificate[]> e : CERTS.entrySet()) {
        Key key = KEYS.get(e.getKey());
        Certificate cert = e.getValue()[0];
        boolean bare = cert instanceof KeyCertificate;  // only a public key, which no CertificateFactory reads back
        StringBuilder v = new StringBuilder();
        if (key == null) {
          v.append(bare ? "public:" + cert.getPublicKey().getAlgorithm() : "cert:" + cert.getType());
          v.append(':').append(b64.encodeToString(cert.getEncoded()));
        } else {
          v.append("private:").append(key.getAlgorithm()).append(':').append(b64.encodeToString(key.getEncoded()));
          v.append(',').append(b64.encodeToString(cert.getPublicKey().getEncoded()));
          if (!bare) for (Certificate c : e.getValue()) v.append(',').append(b64.encodeToString(c.getEncoded()));
        }
        p.setProperty(e.getKey(), v.toString());
      }
      // Written beside it and renamed: a save cut short leaves the last whole file, not a part of this one.
      Path tmp = file.resolveSibling(file.getFileName() + Storage.tmpTag());
      try {
        try (OutputStream out = Files.newOutputStream(tmp)) {
          p.store(out, "apksim test keystore: keys in the clear");
        }
        Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
      } finally {
        Files.deleteIfExists(tmp);
      }
    } catch (IOException | CertificateException e) {
      System.err.println("[apksim] cannot save the keystore: " + e);
    }
  }

  /** {@code chain} is null for a secret key. */
  private static synchronized void put(String alias, Key key, Certificate[] chain) throws KeyStoreException {
    change(() -> {
      KEYS.put(alias, key);
      if (chain != null) CERTS.put(alias, chain);
      else CERTS.remove(alias);
    });
  }

  private static Certificate x509(byte[] der) throws CertificateException {
    return CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(der));
  }

  /** Our own copy of {@code certs}, as a reload reads them: one that would not come back is refused before the alias changes. */
  private static Certificate[] readBack(Certificate... certs) throws KeyStoreException {
    if (certs.length == 1 && certs[0] instanceof KeyCertificate) return new Certificate[] {certs[0]};
    try {
      Certificate[] own = new Certificate[certs.length];
      for (int i = 0; i < own.length; i++) own[i] = x509(certs[i].getEncoded());
      return own;
    } catch (CertificateException e) {
      throw new KeyStoreException(e);
    }
  }

  /** In place of whatever {@code alias} holds, a key too. */
  private static synchronized void putCertificate(String alias, Certificate cert) throws KeyStoreException {
    Certificate[] own = readBack(cert);
    change(() -> {
      KEYS.remove(alias);
      CERTS.put(alias, own);
    });
  }

  // ---------------------------------------------------------------- JCA

  private static final class KeyProvider extends Provider {
    KeyProvider() {
      super("AndroidKeyStore", "1.0", "apksim test keystore");
      put("KeyStore.AndroidKeyStore", Store.class.getName());
      for (String a : new String[] {"AES", "HmacSHA1", "HmacSHA256", "HmacSHA384", "HmacSHA512"}) {
        put("KeyGenerator." + a, SecretGenerator.class.getName());
      }
      put("KeyPairGenerator.EC", PairGenerator.class.getName());
      put("KeyPairGenerator.RSA", PairGenerator.class.getName());
    }

    @Override
    public synchronized Service getService(String type, String algorithm) {
      // Each generator needs to know its algorithm; JCA gives the class no argument, so bind it here.
      Service s = super.getService(type, algorithm);
      if (s == null || !(type.equals("KeyGenerator") || type.equals("KeyPairGenerator"))) return s;
      return new Service(this, type, algorithm, s.getClassName(), null, null) {
        @Override
        public Object newInstance(Object param) {
          return type.equals("KeyGenerator") ? new SecretGenerator(algorithm) : new PairGenerator(algorithm);
        }
      };
    }
  }

  /** KeyStore.getInstance("AndroidKeyStore"): load(null), then entries by alias. */
  public static final class Store extends KeyStoreSpi {
    @Override
    public Key engineGetKey(String alias, char[] password) {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        return KEYS.get(alias);
      }
    }

    @Override
    public KeyStore.Entry engineGetEntry(String alias, KeyStore.ProtectionParameter protParam) {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        Key key = KEYS.get(alias);
        if (key instanceof SecretKey sk) return new KeyStore.SecretKeyEntry(sk);
        if (key instanceof PrivateKey pk) {
          Certificate[] chain = engineGetCertificateChain(alias);
          if (chain != null && chain.length > 0) return new KeyStore.PrivateKeyEntry(pk, chain);
        }
        Certificate cert = engineGetCertificate(alias);
        if (key == null && cert != null) return new KeyStore.TrustedCertificateEntry(cert);
        return null;
      }
    }

    @Override
    public void engineSetEntry(String alias, KeyStore.Entry entry, KeyStore.ProtectionParameter protParam)
        throws KeyStoreException {
      if (entry instanceof KeyStore.SecretKeyEntry se) {
        put(alias, se.getSecretKey(), null);
      } else if (entry instanceof KeyStore.PrivateKeyEntry pe) {
        engineSetKeyEntry(alias, pe.getPrivateKey(), null, pe.getCertificateChain());
      } else if (entry instanceof KeyStore.TrustedCertificateEntry te) {
        putCertificate(alias, te.getTrustedCertificate());
      } else {
        throw new KeyStoreException("unsupported entry: " + entry);
      }
    }

    @Override
    public boolean engineEntryInstanceOf(String alias, Class<? extends KeyStore.Entry> entryClass) {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        Key key = KEYS.get(alias);
        if (entryClass == KeyStore.SecretKeyEntry.class) return key instanceof SecretKey;
        if (entryClass == KeyStore.PrivateKeyEntry.class) return key instanceof PrivateKey && CERTS.containsKey(alias);
        if (entryClass == KeyStore.TrustedCertificateEntry.class) return key == null && CERTS.containsKey(alias);
        return false;
      }
    }

    @Override
    public Certificate[] engineGetCertificateChain(String alias) {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        Certificate[] chain = CERTS.get(alias);
        return chain == null ? null : chain.clone();
      }
    }

    @Override
    public Certificate engineGetCertificate(String alias) {
      Certificate[] chain = engineGetCertificateChain(alias);
      return chain == null ? null : chain[0];
    }

    @Override
    public Date engineGetCreationDate(String alias) {
      return engineContainsAlias(alias) ? new Date() : null;
    }

    @Override
    public void engineSetKeyEntry(String alias, Key key, char[] password, Certificate[] chain) throws KeyStoreException {
      put(alias, key, key instanceof PrivateKey ? readBack(chain) : null);
    }

    @Override
    public void engineSetKeyEntry(String alias, byte[] key, Certificate[] chain) {
      throw new UnsupportedOperationException("encoded key entries");
    }

    @Override
    public void engineSetCertificateEntry(String alias, Certificate cert) throws KeyStoreException {
      synchronized (SimKeyStore.class) {
        // As on Android, where only setEntry puts a certificate in a key's place.
        if (engineIsKeyEntry(alias)) throw new KeyStoreException("Entry exists and is not a trusted certificate");
        if (cert == null) throw new KeyStoreException("certificate is null");
        putCertificate(alias, cert);
      }
    }

    @Override
    public void engineDeleteEntry(String alias) throws KeyStoreException {
      change(() -> {
        KEYS.remove(alias);
        CERTS.remove(alias);
      });
    }

    @Override
    public Enumeration<String> engineAliases() {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        java.util.Set<String> all = new java.util.TreeSet<>(KEYS.keySet());
        all.addAll(CERTS.keySet());
        return Collections.enumeration(all);
      }
    }

    @Override
    public boolean engineContainsAlias(String alias) {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        return KEYS.containsKey(alias) || CERTS.containsKey(alias);
      }
    }

    @Override
    public int engineSize() {
      return Collections.list(engineAliases()).size();
    }

    @Override
    public boolean engineIsKeyEntry(String alias) {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        return KEYS.containsKey(alias);
      }
    }

    @Override
    public boolean engineIsCertificateEntry(String alias) {
      return !engineIsKeyEntry(alias) && engineContainsAlias(alias);
    }

    @Override
    public String engineGetCertificateAlias(Certificate cert) {
      synchronized (SimKeyStore.class) {
        ensureLoaded();
        if (cert == null) return null;
        String found = null;
        int best = 0;
        for (Map.Entry<String, Certificate[]> e : CERTS.entrySet()) {
          Certificate own = e.getValue()[0];
          // The certificate itself, else a KeyCertificate, which stands for any of its key's; of either, a key's before a trusted one.
          int match = own.equals(cert) ? 3
              : own instanceof KeyCertificate && own.getPublicKey().equals(cert.getPublicKey()) ? 1 : 0;
          if (match > 0 && KEYS.containsKey(e.getKey())) match++;
          if (match > best) {
            best = match;
            found = e.getKey();
          }
        }
        return found;
      }
    }

    @Override
    public void engineStore(OutputStream stream, char[] password) throws IOException {
      try {
        change(() -> {});
      } catch (KeyStoreException e) {
        throw new IOException(e.getMessage(), e);
      }
    }

    @Override
    public void engineLoad(InputStream stream, char[] password) {
      // Always loaded: the device's keystore is not a file the app opens.
    }

    @Override
    public void engineLoad(KeyStore.LoadStoreParameter param) {
      // Always loaded: AndroidKeyStore accepts null or AndroidKeyStoreLoadStoreParameter (no password).
    }
  }

  /** KeyGenerator.getInstance(alg, "AndroidKeyStore").init(KeyGenParameterSpec): a key stored under its alias. */
  public static final class SecretGenerator extends KeyGeneratorSpi {
    private final String algorithm;
    private KeyGenParameterSpec spec;
    private SecureRandom random = new SecureRandom();

    public SecretGenerator() {
      this("AES");
    }

    SecretGenerator(String algorithm) {
      this.algorithm = algorithm;
    }

    @Override
    protected void engineInit(SecureRandom r) {
      throw new IllegalStateException("AndroidKeyStore keys need a KeyGenParameterSpec");
    }

    @Override
    protected void engineInit(AlgorithmParameterSpec params, SecureRandom r) throws InvalidAlgorithmParameterException {
      if (!(params instanceof KeyGenParameterSpec s)) throw new InvalidAlgorithmParameterException("need a KeyGenParameterSpec");
      spec = s;
      if (r != null) random = r;
    }

    @Override
    protected void engineInit(int keySize, SecureRandom r) {
      throw new IllegalStateException("AndroidKeyStore keys need a KeyGenParameterSpec");
    }

    @Override
    protected SecretKey engineGenerateKey() {
      int bits = spec.getKeySize() > 0 ? spec.getKeySize() : algorithm.equals("AES") ? 256 : 256;
      byte[] bytes = new byte[bits / 8];
      random.nextBytes(bytes);
      SecretKey key = new SecretKeySpec(bytes, algorithm);
      try {
        put(spec.getKeystoreAlias(), key, null);
      } catch (KeyStoreException e) {
        throw new java.security.ProviderException(e);
      }
      return key;
    }
  }

  /** KeyPairGenerator.getInstance("EC"|"RSA", "AndroidKeyStore"): a pair whose private key is stored. */
  public static final class PairGenerator extends KeyPairGeneratorSpi {
    private final String algorithm;
    private KeyGenParameterSpec spec;

    public PairGenerator() {
      this("EC");
    }

    PairGenerator(String algorithm) {
      this.algorithm = algorithm;
    }

    @Override
    public void initialize(int keySize, SecureRandom random) {
      throw new IllegalStateException("AndroidKeyStore keys need a KeyGenParameterSpec");
    }

    @Override
    public void initialize(AlgorithmParameterSpec params, SecureRandom random) throws InvalidAlgorithmParameterException {
      if (!(params instanceof KeyGenParameterSpec s)) throw new InvalidAlgorithmParameterException("need a KeyGenParameterSpec");
      spec = s;
    }

    @Override
    public KeyPair generateKeyPair() {
      try {
        java.security.KeyPairGenerator g = java.security.KeyPairGenerator.getInstance(algorithm);
        AlgorithmParameterSpec inner = spec.getAlgorithmParameterSpec();
        if (inner != null) {
          g.initialize(inner);
        } else if (algorithm.equals("EC")) {
          g.initialize(new ECGenParameterSpec("secp256r1"));
        } else {
          g.initialize(new RSAKeyGenParameterSpec(spec.getKeySize() > 0 ? spec.getKeySize() : 2048, BigInteger.valueOf(65537)));
        }
        KeyPair pair = g.generateKeyPair();
        put(spec.getKeystoreAlias(), pair.getPrivate(), new Certificate[] {new KeyCertificate(pair.getPublic())});
        return pair;
      } catch (java.security.GeneralSecurityException e) {
        throw new IllegalStateException(e);
      }
    }
  }

  /** What getCertificate(alias) gives back: enough to get the public key, as apps do. */
  private static final class KeyCertificate extends Certificate {
    private final PublicKey key;

    KeyCertificate(PublicKey key) {
      super("X.509");
      this.key = key;
    }

    @Override
    public byte[] getEncoded() {
      return key.getEncoded();
    }

    @Override
    public void verify(PublicKey k) {}

    @Override
    public void verify(PublicKey k, String sigProvider) {}

    @Override
    public String toString() {
      return "apksim keystore certificate for " + key.getAlgorithm() + " key";
    }

    @Override
    public PublicKey getPublicKey() {
      return key;
    }
  }
}
