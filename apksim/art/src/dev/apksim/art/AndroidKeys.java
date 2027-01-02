package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.interfaces.RSAKey;
import java.security.interfaces.ECKey;
import java.security.spec.*;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import javax.crypto.*;
import javax.crypto.spec.SecretKeySpec;
import javax.security.auth.x500.X500Principal;

/**
 * The Android key store. It lives in this VM's memory and dies with it, like the app's files. The keys are software
 * keys, so the JDK's ciphers use them directly, but the app cannot read their bytes, as on a phone.
 */
final class AndroidKeys {
  private static final String SPEC = "Landroid/security/keystore/KeyGenParameterSpec;", INFO = "Landroid/security/keystore/KeyInfo;",
      PROTECTION = "Landroid/security/keystore/KeyProtection;", STRING = "Ljava/lang/String;";
  private static final int GENERATED = 1, IMPORTED = 2;

  record Entry(Key key, Certificate[] chain, Certificate trusted, Date created, Obj spec, int origin) {}
  final Map<String, Entry> entries = new ConcurrentHashMap<>();
  static AndroidKeys of(Vm vm) { return vm.state(AndroidKeys.class, v -> new AndroidKeys()); }

  private Entry entry(Object key) {
    for (Entry e : entries.values()) if (e.key == key) return e;
    return null;
  }

  private static boolean remote(Vm vm) { return vm.processes != null && vm.processes.isOther(); }

  private static Entry remoteGet(Vm vm, String alias) {
    Parcels reply = vm.processes.ksRpc(ArtProcesses.KS_GET, p -> p.writeString(alias));
    if (reply.readInt() == 0) return null;
    try { return ArtProcesses.readKeyEntry(reply); }
    catch (Exception e) { return null; }
  }

  private static void remotePut(Vm vm, String alias, Entry entry) {
    vm.processes.ksRpc(ArtProcesses.KS_PUT, p -> {
      p.writeString(alias);
      try { ArtProcesses.writeKeyEntry(entry, p); }
      catch (Exception e) { throw new RuntimeException(e); }
    });
  }

  static final class Store extends KeyStoreSpi {
    private final Vm vm;
    private final Map<String, Entry> entries;
    private final boolean fixed;
    Store(Vm vm, Map<String, Entry> entries, boolean fixed) { this.vm = vm; this.entries = entries; this.fixed = fixed; }

    private void change() throws KeyStoreException { if (fixed) throw new KeyStoreException("Not supported on a read-only store"); }
    private boolean isRemote() { return !fixed && remote(vm); }
    private Entry lookup(String alias) { return isRemote() ? remoteGet(vm, alias) : entries.get(alias); }

    @Override public Key engineGetKey(String alias, char[] password) { Entry e = lookup(alias); return e == null ? null : e.key; }
    @Override public Certificate[] engineGetCertificateChain(String alias) { Entry e = lookup(alias); return e == null || e.chain == null ? null : e.chain.clone(); }
    @Override public Certificate engineGetCertificate(String alias) {
      Entry e = lookup(alias);
      return e == null ? null : e.trusted != null ? e.trusted : e.chain == null || e.chain.length == 0 ? null : e.chain[0];
    }
    @Override public Date engineGetCreationDate(String alias) { Entry e = lookup(alias); return e == null ? null : e.created; }
    @Override public void engineSetKeyEntry(String alias, Key key, char[] password, Certificate[] chain) throws KeyStoreException {
      if (password != null && password.length > 0) throw new KeyStoreException("entries cannot be protected with passwords");
      put(alias, key, chain, null);
    }
    private void put(String alias, Key key, Certificate[] chain, Obj spec) throws KeyStoreException {
      change();
      Entry made = new Entry(own(key), chain, null, new Date(), spec, IMPORTED);
      if (isRemote()) remotePut(vm, alias, made);
      else entries.put(alias, made);
    }
    @Override public void engineSetKeyEntry(String alias, byte[] key, Certificate[] chain) throws KeyStoreException { throw new KeyStoreException("Operation not supported because key encoding is unknown"); }
    @Override public void engineSetCertificateEntry(String alias, Certificate c) throws KeyStoreException {
      change();
      Entry old = lookup(alias);
      if (old != null && old.key != null) throw new KeyStoreException("Entry exists and is not a trusted certificate");
      Entry made = new Entry(null, null, c, new Date(), null, 0);
      if (isRemote()) remotePut(vm, alias, made);
      else entries.put(alias, made);
    }
    @Override public void engineDeleteEntry(String alias) throws KeyStoreException {
      change();
      if (isRemote()) vm.processes.ksRpc(ArtProcesses.KS_DELETE, p -> p.writeString(alias));
      else entries.remove(alias);
    }
    @Override public Enumeration<String> engineAliases() {
      if (isRemote()) {
        String[] aliases = vm.processes.ksRpc(ArtProcesses.KS_ALIASES, p -> {}).readStrings(vm);
        return Collections.enumeration(aliases == null ? List.of() : Arrays.asList(aliases));
      }
      return Collections.enumeration(new TreeSet<>(entries.keySet()));
    }
    @Override public boolean engineContainsAlias(String alias) {
      if (isRemote()) return vm.processes.ksRpc(ArtProcesses.KS_CONTAINS, p -> p.writeString(alias)).readInt() != 0;
      return entries.containsKey(alias);
    }
    @Override public int engineSize() {
      if (isRemote()) return vm.processes.ksRpc(ArtProcesses.KS_SIZE, p -> {}).readInt();
      return entries.size();
    }
    @Override public boolean engineIsKeyEntry(String alias) { Entry e = lookup(alias); return e != null && e.key != null; }
    @Override public boolean engineIsCertificateEntry(String alias) { Entry e = lookup(alias); return e != null && e.trusted != null; }
    @Override public String engineGetCertificateAlias(Certificate c) {
      for (Enumeration<String> it = engineAliases(); it.hasMoreElements(); ) {
        String alias = it.nextElement();
        if (c.equals(engineGetCertificate(alias))) return alias;
      }
      return null;
    }
    @Override public KeyStore.Entry engineGetEntry(String alias, KeyStore.ProtectionParameter ignored) {
      Entry e = lookup(alias);
      return e == null ? null : e.trusted != null ? new KeyStore.TrustedCertificateEntry(e.trusted)
          : e.key instanceof SecretKey k ? new KeyStore.SecretKeyEntry(k) : new KeyStore.PrivateKeyEntry((PrivateKey) e.key, e.chain);
    }
    @Override public void engineSetEntry(String alias, KeyStore.Entry entry, KeyStore.ProtectionParameter how) throws KeyStoreException {
      Obj spec = null;
      if (how != null) {
        Object guest = vm.bridge.toGuest(how);
        if (guest instanceof Obj o && vm.isInstance(o, PROTECTION)) spec = o;
        else throw new KeyStoreException("Unsupported protection parameter class: " + vm.binaryName(vm.type(guest)));
      }
      if (entry instanceof KeyStore.TrustedCertificateEntry t) engineSetCertificateEntry(alias, t.getTrustedCertificate());
      else if (entry instanceof KeyStore.PrivateKeyEntry p) put(alias, p.getPrivateKey(), p.getCertificateChain(), spec);
      else if (entry instanceof KeyStore.SecretKeyEntry s) put(alias, s.getSecretKey(), null, spec);
      else throw new KeyStoreException("Unsupported entry class: " + entry.getClass().getName());
    }
    @Override public void engineStore(OutputStream out, char[] password) { throw new UnsupportedOperationException("Can not serialize AndroidKeyStore to OutputStream"); }
    @Override public void engineLoad(InputStream in, char[] password) {
      if (in != null) throw new IllegalArgumentException("InputStream not supported");
      if (password != null) throw new IllegalArgumentException("password not supported");
    }
  }

  /** A copy that only the store has: the app's own key object stays readable, and the stored one is not. */
  private static Key own(Key key) throws KeyStoreException {
    byte[] bytes = key.getEncoded();
    if (bytes == null) throw new KeyStoreException("Key does not export its key material");
    try {
      return key instanceof PrivateKey ? KeyFactory.getInstance(key.getAlgorithm()).generatePrivate(new PKCS8EncodedKeySpec(bytes))
          : new SecretKeySpec(bytes, key.getAlgorithm());
    } catch (GeneralSecurityException e) { throw new KeyStoreException(e); }
  }

  // ---- making keys ----

  private static Object read(Vm vm, Obj spec, String getter, String type) { return vm.call(spec, getter, "()" + type); }

  /** The guest's KeyGenParameterSpec. A key that needs the user to unlock it needs a screen lock, which this device has not. */
  private static Obj spec(Vm vm, AlgorithmParameterSpec params) throws InvalidAlgorithmParameterException {
    if (!(vm.bridge.toGuest(params) instanceof Obj o) || !vm.isInstance(o, SPEC))
      throw new InvalidAlgorithmParameterException("KeyGenParameterSpec required to initialize this generator");
    if ((int) read(vm, o, "isUserAuthenticationRequired", "Z") != 0)
      throw new InvalidAlgorithmParameterException(new IllegalStateException("Secure lock screen must be enabled to create keys requiring user authentication"));
    return o;
  }

  /** The key store's own service for an algorithm, or null when the ordinary one will do. */
  static Object service(Vm vm, String type, String algorithm) throws GeneralSecurityException {
    return switch (type) {
      case "Ljavax/crypto/KeyGenerator;" -> new KeyGenerator(new Secret(vm, algorithm), GuestSecurity.ANDROID, algorithm) {};
      case "Ljava/security/KeyPairGenerator;" -> new Pair(vm, algorithm);
      case "Ljava/security/KeyFactory;" -> new KeyFactory(new Info(), GuestSecurity.ANDROID, algorithm) {};
      case "Ljavax/crypto/SecretKeyFactory;" -> new SecretKeyFactory(new SecretInfo(), GuestSecurity.ANDROID, algorithm) {};
      default -> null;
    };
  }

  private static final class Secret extends KeyGeneratorSpi {
    private final Vm vm;
    private final String algorithm;
    private final KeyGenerator real;
    private Obj spec;
    Secret(Vm vm, String algorithm) throws GeneralSecurityException { this.vm = vm; this.algorithm = algorithm; real = KeyGenerator.getInstance(algorithm); }

    @Override protected void engineInit(SecureRandom random) { throw new UnsupportedOperationException("Cannot initialize without a KeyGenParameterSpec parameter"); }
    @Override protected void engineInit(int size, SecureRandom random) { engineInit(random); }
    @Override protected void engineInit(AlgorithmParameterSpec params, SecureRandom random) throws InvalidAlgorithmParameterException {
      Obj o = spec(vm, params);
      int size = (int) read(vm, o, "getKeySize", "I");
      if (algorithm.equals("AES")) {
        if (size != -1 && size != 128 && size != 192 && size != 256) throw new InvalidAlgorithmParameterException("Unsupported key size: " + size + ". Supported: 128, 192, 256.");
        real.init(size == -1 ? 128 : size);
      } else if (size > 0) real.init(size);
      else if (algorithm.toUpperCase(Locale.ROOT).startsWith("HMACSHA")) { // the digest's own size is the default
        int digest = Integer.parseInt(algorithm.substring(7));
        real.init(digest == 1 ? 160 : digest);
      }
      spec = o;
    }
    @Override protected SecretKey engineGenerateKey() {
      if (spec == null) throw new IllegalStateException("Not initialized");
      SecretKey key = new SecretKeySpec(real.generateKey().getEncoded(), algorithm);
      String alias = (String) read(vm, spec, "getKeystoreAlias", STRING);
      Entry entry = new Entry(key, null, null, new Date(), spec, GENERATED);
      if (remote(vm)) remotePut(vm, alias, entry);
      else of(vm).entries.put(alias, entry);
      return key;
    }
  }

  private static final class Pair extends KeyPairGenerator {
    private final Vm vm;
    private final KeyPairGenerator real;
    private Obj spec;
    Pair(Vm vm, String algorithm) throws GeneralSecurityException {
      super(algorithm);
      this.vm = vm;
      if (!algorithm.equals("RSA") && !algorithm.equals("EC")) throw new NoSuchAlgorithmException("no such algorithm: " + algorithm + " for provider AndroidKeyStore");
      real = KeyPairGenerator.getInstance(algorithm);
    }
    @Override public void initialize(int size, SecureRandom random) { throw new IllegalArgumentException("Cannot initialize without a KeyGenParameterSpec parameter"); }
    @Override public void initialize(AlgorithmParameterSpec params) throws InvalidAlgorithmParameterException { initialize(params, null); }
    @Override public void initialize(AlgorithmParameterSpec params, SecureRandom random) throws InvalidAlgorithmParameterException {
      Obj o = spec(vm, params);
      int size = (int) read(vm, o, "getKeySize", "I");
      AlgorithmParameterSpec own = (AlgorithmParameterSpec) vm.bridge.toHost(read(vm, o, "getAlgorithmParameterSpec", "Ljava/security/spec/AlgorithmParameterSpec;"), AlgorithmParameterSpec.class);
      if (own != null) real.initialize(own);
      else if (getAlgorithm().equals("RSA")) real.initialize(size == -1 ? 2048 : size);
      else real.initialize(new ECGenParameterSpec(switch (size) {
        case -1, 256 -> "secp256r1";
        case 384 -> "secp384r1";
        case 521 -> "secp521r1";
        default -> throw new InvalidAlgorithmParameterException("Unsupported EC key size: " + size);
      }));
      spec = o;
    }
    @Override public KeyPair generateKeyPair() {
      if (spec == null) throw new IllegalStateException("Not initialized");
      KeyPair pair = real.generateKeyPair();
      try {
        Certificate own = certificate(pair, host("getCertificateSubject", X500Principal.class),
            host("getCertificateSerialNumber", BigInteger.class), host("getCertificateNotBefore", Date.class), host("getCertificateNotAfter", Date.class));
        String alias = (String) read(vm, spec, "getKeystoreAlias", STRING);
        Entry entry = new Entry(pair.getPrivate(), new Certificate[]{own}, null, new Date(), spec, GENERATED);
        if (remote(vm)) remotePut(vm, alias, entry);
        else of(vm).entries.put(alias, entry);
      } catch (GeneralSecurityException e) { throw new ProviderException("Failed to generate self-signed certificate", e); }
      return pair;
    }
    private <T> T host(String getter, Class<T> type) { return type.cast(vm.bridge.toHost(read(vm, spec, getter, type.descriptorString()), type)); }
  }

  // ---- what is known about a key ----

  private static Object info(Vm vm, Object key) throws InvalidKeySpecException {
    AndroidKeys keys = of(vm);
    Entry e = keys.entry(key);
    if (e == null) throw new InvalidKeySpecException("Unsupported key type: " + (key == null ? null : key.getClass().getSimpleName()) + ". This KeyFactory supports only Android Keystore asymmetric keys");
    if (e.spec == null || !vm.isInstance(e.spec, SPEC)) throw new UnsupportedOperationException("KeyInfo of an imported key");
    int size = key instanceof RSAKey r ? r.getModulus().bitLength() : key instanceof ECKey c ? c.getParams().getCurve().getField().getFieldSize() : ((Key) key).getEncoded().length * 8;
    Obj info = vm.allocate(INFO);
    vm.call(info, "<init>", "(" + SPEC + "II)V", e.spec, size, e.origin);
    return info;
  }

  /** Android's factories only describe stored keys: getKeySpec is answered for KeyInfo before this is reached. */
  private static final class Info extends KeyFactorySpi {
    @Override protected PublicKey engineGeneratePublic(KeySpec s) throws InvalidKeySpecException { throw new InvalidKeySpecException("To generate a key pair in Android Keystore, use KeyPairGenerator initialized with KeyGenParameterSpec"); }
    @Override protected PrivateKey engineGeneratePrivate(KeySpec s) throws InvalidKeySpecException { throw new InvalidKeySpecException("To generate a key pair in Android Keystore, use KeyPairGenerator initialized with KeyGenParameterSpec"); }
    @Override protected <T extends KeySpec> T engineGetKeySpec(Key key, Class<T> type) throws InvalidKeySpecException { throw new InvalidKeySpecException("Unsupported key spec: " + type.getName()); }
    @Override protected Key engineTranslateKey(Key key) throws InvalidKeyException { throw new InvalidKeyException("To import a key into Android Keystore, use KeyStore.setEntry"); }
  }
  private static final class SecretInfo extends SecretKeyFactorySpi {
    @Override protected SecretKey engineGenerateSecret(KeySpec s) throws InvalidKeySpecException { throw new InvalidKeySpecException("To generate secret key in Android Keystore, use KeyGenerator initialized with KeyGenParameterSpec"); }
    @Override protected KeySpec engineGetKeySpec(SecretKey key, Class<?> type) throws InvalidKeySpecException { throw new InvalidKeySpecException("Unsupported key spec: " + type.getName()); }
    @Override protected SecretKey engineTranslateKey(SecretKey key) throws InvalidKeyException { throw new InvalidKeyException("To import a secret key into Android Keystore, use KeyStore.setEntry"); }
  }

  static void install(HostHooks.Table t) {
    String key = "Ljava/security/Key;", type = "Ljava/lang/Class;", spec = "Ljava/security/spec/KeySpec;";
    for (String getter : new String[]{"getEncoded()[B", "getFormat()" + STRING}) {
      Core.Op plain = Core.library(Key.class, key, getter.substring(0, getter.indexOf('(')), getter.substring(getter.indexOf('(')));
      t.on(key, getter, (vm, self, a) -> of(vm).entry(self instanceof Obj o ? Bridge.data(o) : self) != null ? null : plain.call(vm, self, a));
    }
    Object[][] factories = {{"Ljava/security/KeyFactory;", key, KeyFactory.class}, {"Ljavax/crypto/SecretKeyFactory;", "Ljavax/crypto/SecretKey;", SecretKeyFactory.class}};
    for (Object[] f : factories) {
      String owner = (String) f[0], desc = "(" + f[1] + type + ")" + spec;
      Core.Op plain = Core.library((Class<?>) f[2], owner, "getKeySpec", desc);
      t.on(owner, "getKeySpec" + desc, (vm, self, a) -> a[1] instanceof Vm.Type c && c.descriptor().equals(INFO)
          ? info(vm, a[0] instanceof Obj o ? Bridge.data(o) : a[0]) : plain.call(vm, self, a));
    }
  }

  // ---- the certificate every new key pair comes with ----

  private static byte[] der(int tag, byte[]... parts) {
    ByteArrayOutputStream body = new ByteArrayOutputStream(), out = new ByteArrayOutputStream();
    for (byte[] part : parts) body.writeBytes(part);
    int n = body.size();
    out.write(tag);
    if (n < 128) out.write(n);
    else {
      byte[] size = BigInteger.valueOf(n).toByteArray();
      int from = size[0] == 0 ? 1 : 0;
      out.write(0x80 | size.length - from);
      out.write(size, from, size.length - from);
    }
    out.writeBytes(body.toByteArray());
    return out.toByteArray();
  }

  private static byte[] when(Date date) {
    var at = Instant.ofEpochMilli(date.getTime()).atOffset(ZoneOffset.UTC);
    boolean old = at.getYear() >= 1950 && at.getYear() < 2050; // X.509 has a short form for these years, and requires it
    return der(old ? 0x17 : 0x18, at.format(DateTimeFormatter.ofPattern(old ? "yyMMddHHmmss'Z'" : "yyyyMMddHHmmss'Z'", Locale.ROOT)).getBytes(StandardCharsets.US_ASCII));
  }

  private static Certificate certificate(KeyPair pair, X500Principal subject, BigInteger serial, Date from, Date to) throws GeneralSecurityException {
    boolean rsa = pair.getPrivate().getAlgorithm().equals("RSA");
    // sha256WithRSAEncryption (1.2.840.113549.1.1.11) with its NULL, or ecdsa-with-SHA256 (1.2.840.10045.4.3.2)
    byte[] algorithm = der(0x30, der(6, HexFormat.of().parseHex(rsa ? "2a864886f70d01010b" : "2a8648ce3d040302")), rsa ? der(5) : new byte[0]);
    byte[] body = der(0x30, der(0xa0, der(2, new byte[]{2})), der(2, serial.toByteArray()), algorithm, subject.getEncoded(),
        der(0x30, when(from), when(to)), subject.getEncoded(), pair.getPublic().getEncoded());
    Signature s = Signature.getInstance(rsa ? "SHA256withRSA" : "SHA256withECDSA");
    s.initSign(pair.getPrivate());
    s.update(body);
    byte[] whole = der(0x30, body, algorithm, der(3, new byte[]{0}, s.sign()));
    return CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(whole));
  }

  private AndroidKeys() {}
}
