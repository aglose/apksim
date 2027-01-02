package dev.apksim.art;

import java.io.*;
import java.security.*;
import java.security.cert.Certificate;
import java.security.cert.X509Certificate;
import java.security.spec.AlgorithmParameterSpec;
import java.util.*;
import java.util.function.Predicate;
import javax.crypto.*;
import javax.net.ssl.*;

/**
 * Security names Android has and the JDK does not: its key store types, providers and algorithm names.
 * {@link AndroidKeys} is the Android key store itself.
 */
final class GuestSecurity {
  private static final String STORE = "AndroidKeyStore", STRING = "Ljava/lang/String;", PROVIDER = "Ljava/security/Provider;";
  static final Provider ANDROID = new Provider(STORE, "1.0", "Android KeyStore security provider") {};

  private static KeyStore store(Vm vm, Map<String, AndroidKeys.Entry> entries, String name, boolean fixed) { return new KeyStore(new AndroidKeys.Store(vm, entries, fixed), ANDROID, name) {}; }

  static List<X509Certificate> extraTrustedCertificates(Vm vm) {
    return vm == null ? List.of() : vm.net.trustedCerts();
  }

  private static KeyStore keyStore(Vm vm, String type) throws GeneralSecurityException {
    return switch (type) {
      case STORE -> store(vm, AndroidKeys.of(vm).entries, STORE, false);
      case "AndroidCAStore" -> {
        Map<String, AndroidKeys.Entry> roots = new TreeMap<>();
        for (X509Certificate c : systemTrust().getAcceptedIssuers())
          roots.put("system:" + Integer.toHexString(c.getSubjectX500Principal().hashCode()) + "." + c.getSerialNumber().toString(16), new AndroidKeys.Entry(null, null, c, c.getNotBefore(), null, 0));
        for (X509Certificate c : extraTrustedCertificates(vm))
          roots.put("user:" + Integer.toHexString(c.getSubjectX500Principal().hashCode()) + "." + c.getSerialNumber().toString(16), new AndroidKeys.Entry(null, null, c, c.getNotBefore(), null, 0));
        yield store(vm, roots, type, true);
      }
      // Bouncy Castle's own format is Android's default. An app that creates one only cares that it can read it back.
      case "BKS", "BouncyCastle" -> new KeyStore(new Alias("PKCS12"), ANDROID, type) {};
      default -> KeyStore.getInstance(type);
    };
  }

  /** A key store of another type under Android's name. A real BKS file is refused by its content. */
  private static final class Alias extends KeyStoreSpi {
    private final KeyStore real;
    Alias(String type) throws KeyStoreException { real = KeyStore.getInstance(type); }
    private static char[] pass(char[] p) { return p == null ? new char[0] : p; }
    @Override public Key engineGetKey(String a, char[] p) throws NoSuchAlgorithmException, UnrecoverableKeyException { return get(() -> real.getKey(a, pass(p))); }
    @Override public Certificate[] engineGetCertificateChain(String a) { return plain(() -> real.getCertificateChain(a)); }
    @Override public Certificate engineGetCertificate(String a) { return plain(() -> real.getCertificate(a)); }
    @Override public Date engineGetCreationDate(String a) { return plain(() -> real.getCreationDate(a)); }
    @Override public void engineSetKeyEntry(String a, Key k, char[] p, Certificate[] c) throws KeyStoreException { real.setKeyEntry(a, k, pass(p), c); }
    @Override public void engineSetKeyEntry(String a, byte[] k, Certificate[] c) throws KeyStoreException { real.setKeyEntry(a, k, c); }
    @Override public void engineSetCertificateEntry(String a, Certificate c) throws KeyStoreException { real.setCertificateEntry(a, c); }
    @Override public void engineDeleteEntry(String a) throws KeyStoreException { real.deleteEntry(a); }
    @Override public Enumeration<String> engineAliases() { return plain(real::aliases); }
    @Override public boolean engineContainsAlias(String a) { return plain(() -> real.containsAlias(a)); }
    @Override public int engineSize() { return plain(real::size); }
    @Override public boolean engineIsKeyEntry(String a) { return plain(() -> real.isKeyEntry(a)); }
    @Override public boolean engineIsCertificateEntry(String a) { return plain(() -> real.isCertificateEntry(a)); }
    @Override public String engineGetCertificateAlias(Certificate c) { return plain(() -> real.getCertificateAlias(c)); }
    @Override public void engineStore(OutputStream out, char[] p) throws IOException, NoSuchAlgorithmException, java.security.cert.CertificateException {
      try { real.store(out, pass(p)); } catch (KeyStoreException e) { throw new IOException(e); }
    }
    @Override public void engineLoad(InputStream in, char[] p) throws IOException, NoSuchAlgorithmException, java.security.cert.CertificateException {
      if (in == null) { real.load(null, null); return; }
      BufferedInputStream data = new BufferedInputStream(in);
      data.mark(4);
      byte[] start = data.readNBytes(4);
      data.reset();
      if (start.length == 4 && start[0] == 0 && start[1] == 0 && start[2] == 0 && start[3] <= 2) {
        Bks.load(real, new DataInputStream(data), p);
        return;
      }
      real.load(data, pass(p));
    }
    private interface Call<T> { T get() throws GeneralSecurityException; }
    private static <T> T plain(Call<T> c) { try { return c.get(); } catch (GeneralSecurityException e) { throw new IllegalStateException(e); } }
    private static <T> T get(Call<T> c) throws NoSuchAlgorithmException, UnrecoverableKeyException {
      try { return c.get(); }
      catch (NoSuchAlgorithmException | UnrecoverableKeyException e) { throw e; }
      catch (GeneralSecurityException e) { throw new IllegalStateException(e); }
    }
  }

  /** The certificate entries of a Bouncy Castle key store file, which is how apps ship pinned roots. */
  private static final class Bks {
    static void load(KeyStore to, DataInputStream in, char[] password) throws IOException, NoSuchAlgorithmException, java.security.cert.CertificateException {
      to.load(null, null);
      int version = in.readInt();
      in.readFully(new byte[length(in)]); // salt
      in.readInt(); // iterations
      for (int type; (type = in.read()) > 0;) {
        String alias = in.readUTF();
        in.readLong();
        for (int chain = in.readInt(); chain > 0; chain--) certificate(in);
        if (type != 1) throw new UnsupportedOperationException("key entries of a BKS file (version " + version + ")");
        Certificate c = certificate(in);
        try { to.setCertificateEntry(alias, c); } catch (KeyStoreException e) { throw new IOException(e); }
      }
    }
    private static int length(DataInputStream in) throws IOException {
      int n = in.readInt();
      if (n < 0 || n > 1 << 24) throw new IOException("Wrong version of key store.");
      return n;
    }
    private static Certificate certificate(DataInputStream in) throws IOException, java.security.cert.CertificateException {
      String type = in.readUTF();
      byte[] bytes = new byte[length(in)];
      in.readFully(bytes);
      return java.security.cert.CertificateFactory.getInstance(type).generateCertificate(new ByteArrayInputStream(bytes));
    }
  }

  private static X509TrustManager trust;
  private static synchronized X509TrustManager systemTrust() throws GeneralSecurityException {
    if (trust == null) {
      TrustManagerFactory f = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
      f.init((KeyStore) null);
      trust = (X509TrustManager) f.getTrustManagers()[0];
    }
    return trust;
  }

  /** A provider under the name a device has, with the services of the JDK's own providers. */
  private static final class Named extends Provider {
    Named(String name, String info, Predicate<Service> which) {
      super(name, "1.0", info);
      Set<String> seen = new HashSet<>();
      for (Provider p : Security.getProviders()) for (Service s : p.getServices())
        if (which.test(s) && seen.add(s.getType() + "." + s.getAlgorithm()))
          putService(new Service(this, s.getType(), s.getAlgorithm(), s.getClassName(), null, null) {
            @Override public Object newInstance(Object parameter) throws NoSuchAlgorithmException { return s.newInstance(parameter); }
            @Override public boolean supportsParameter(Object parameter) { return s.supportsParameter(parameter); }
          });
    }
  }
  private static final Map<String, Provider> DEVICE = new LinkedHashMap<>();
  static synchronized Map<String, Provider> device() {
    if (DEVICE.isEmpty()) {
      List<Provider> all = List.of(new Named("AndroidNSSP", "Android Network Security Policy Provider", s -> s.getType().equals("TrustManagerFactory")),
          new Named("AndroidOpenSSL", "Android's OpenSSL-backed security provider", s -> !s.getType().equals("KeyStore") && !s.getType().equals("TrustManagerFactory")),
          new Named("CertPathProvider", "Provider of CertPathBuilder and CertPathVerifier", s -> s.getType().startsWith("CertPath")),
          new Named("AndroidKeyStoreBCWorkaround", "Android KeyStore security provider to work around Bouncy Castle", s -> switch (s.getType()) {
            // SunMSCAPI's exact RSA/ECB/PKCS1Padding beats SunJCE's RSA here but can't use AndroidKeys' Java private keys.
            case "Cipher" -> !s.getProvider().getName().equals("SunMSCAPI");
            case "Mac", "Signature" -> true;
            default -> false;
          }),
          new Named("BC", "BouncyCastle Security Provider", s -> true),
          new Named("HarmonyJSSE", "Harmony JSSE Provider", s -> s.getType().equals("KeyManagerFactory")), ANDROID);
      for (Provider p : all) DEVICE.put(p.getName(), p);
    }
    return DEVICE;
  }

  static void install(HostHooks.Table t) {
    GuestProviders.install(t);
    AndroidKeys.install(t);
    String ks = "Ljava/security/KeyStore;", cipher = "Ljavax/crypto/Cipher;";
    Core.Op stores = (vm, self, a) -> keyStore(vm, (String) Objects.requireNonNull(a[0]));
    GuestProviders.service(t, ks, stores, stores);
    t.on(ks, "getDefaultType()" + STRING, (vm, self, a) -> "BKS");
    // Conscrypt and Bouncy Castle know PKCS#5 padding of 16-byte blocks by its proper name too.
    Core.Op ciphers = (vm, self, a) -> {
      String name = ((String) Objects.requireNonNull(a[0])).replaceFirst("(?i)PKCS7Padding$", "PKCS5Padding");
      if (a.length == 2 && "AndroidKeyStoreBCWorkaround".equals(a[1])) {
        if (!name.matches("(?i)AES/((ECB|CBC)/(NoPadding|PKCS5Padding)|(CTR|GCM)/NoPadding)|RSA/(ECB|None)/(NoPadding|PKCS1Padding|OAEP(WithSHA-(1|224|256|384|512)AndMGF1)?Padding)"))
          throw new NoSuchAlgorithmException(name);
        return Cipher.getInstance(name.replaceFirst("(?i)^RSA/None/", "RSA/ECB/"), device().get(a[1]));
      }
      Provider password = a.length == 1 || "BC".equals(a[1]) ? PasswordCiphers.of("Cipher", name) : null;
      if (password != null) return Cipher.getInstance(name, password);
      return Cipher.getInstance(name);
    };
    // Android accepts raw output from a key derivation as AES material. The JDK
    // additionally requires the key algorithm label to match the cipher.
    for (String extra : new String[]{"", "Ljava/security/spec/AlgorithmParameterSpec;", "Ljava/security/AlgorithmParameters;"})
      for (String random : new String[]{"", "Ljava/security/SecureRandom;"}) {
        String signature = "(ILjava/security/Key;" + extra + random + ")V";
        Core.Op init = Core.library(Cipher.class, cipher, "init", signature);
        t.on(cipher, "init" + signature, (vm, self, a) -> {
          if (self instanceof Cipher c && c.getAlgorithm().regionMatches(true, 0, "AES/", 0, 4)
              && vm.bridge.toHost(a[1], Key.class) instanceof SecretKey key
              && "RAW".equalsIgnoreCase(key.getFormat()) && !"AES".equalsIgnoreCase(key.getAlgorithm())) {
            byte[] encoded = key.getEncoded();
            if (encoded != null) {
              a = a.clone();
              a[1] = new javax.crypto.spec.SecretKeySpec(encoded, "AES");
            }
          }
          try {
            return init.call(vm, self, a);
          } catch (Throwable thrown) {
            Throwable cause = thrown instanceof Vm.Thrown vt && vt.value instanceof Throwable inner ? inner : thrown;
            // Android's provider lets an AES/GCM cipher re-init with the same key and IV; the JDK refuses.
            if (cause instanceof InvalidAlgorithmParameterException e && self instanceof Cipher
                && a.length >= 3 && ((int) a[0] == Cipher.ENCRYPT_MODE || (int) a[0] == Cipher.WRAP_MODE)
                && vm.bridge.toHost(a[2], AlgorithmParameterSpec.class) instanceof javax.crypto.spec.GCMParameterSpec spec
                && e.getMessage() != null && e.getMessage().contains("reuse iv")) {
              byte[] iv = spec.getIV();
              for (int i = 0; i < iv.length; i++) iv[i] = (byte) ~iv[i];
              Object[] other = a.clone();
              other[2] = new javax.crypto.spec.GCMParameterSpec(spec.getTLen(), iv);
              init.call(vm, self, other);
              return init.call(vm, self, a);
            }
            throw thrown;
          }
        });
      }
    GuestProviders.service(t, cipher, ciphers, ciphers);
    // The JDK names other providers. Android's own names must resolve to an equivalent algorithm.
    for (String type : new String[]{"Ljava/security/MessageDigest;", "Ljava/security/Signature;", "Ljava/security/KeyFactory;", "Ljava/security/SecureRandom;",
        "Ljava/security/AlgorithmParameters;", "Ljava/security/AlgorithmParameterGenerator;", "Ljava/security/cert/CertPathBuilder;", "Ljava/security/cert/CertPathValidator;",
        "Ljavax/crypto/Mac;", "Ljavax/crypto/SecretKeyFactory;", "Ljavax/net/ssl/SSLContext;", "Ljava/security/cert/CertificateFactory;",
        "Ljavax/net/ssl/TrustManagerFactory;", "Ljavax/net/ssl/KeyManagerFactory;", "Ljavax/crypto/KeyAgreement;", "Ljavax/crypto/KeyGenerator;", "Ljava/security/KeyPairGenerator;"}) {
      Core.Op library = Core.library(HostApi.type(type), type, "getInstance", "(" + STRING + ")" + type);
      Core.Op plain = !type.equals("Ljavax/crypto/SecretKeyFactory;") ? library : (vm, self, a) -> {
        Provider password = a[0] instanceof String name ? PasswordCiphers.of("SecretKeyFactory", name) : null;
        return password == null ? library.call(vm, self, a) : SecretKeyFactory.getInstance((String) a[0], password);
      };
      Core.Op named = Core.library(HostApi.type(type), type, "getInstance", "(" + STRING + STRING + ")" + type);
      GuestProviders.service(t, type, plain, (vm, self, a) -> {
        Object stored = STORE.equals(a[1]) ? AndroidKeys.service(vm, type, (String) a[0]) : null;
        if (stored != null) return stored;
        boolean android = a[1] != null && (a[1].equals("Conscrypt") || device().containsKey((String) a[1]));
        return android ? plain.call(vm, null, new Object[]{a[0]}) : named.call(vm, null, a);
      });
    }
    // Devices return the certificate algorithm names of their own provider.
    t.on("Ljavax/net/ssl/TrustManagerFactory;", "getDefaultAlgorithm()" + STRING, (vm, self, a) -> "PKIX");
    t.on("Ljavax/net/ssl/KeyManagerFactory;", "getDefaultAlgorithm()" + STRING, (vm, self, a) -> "PKIX");

    // Per-VM --network-trust hooks: apply custom CA trust to TrustManagerFactory, SSLContext, SSLSocketFactory,
    // and HttpsURLConnection without mutating process-wide JVM defaults. With or without it, an authority that is
    // missing is told (TlsTrust).
    t.on("Ljavax/net/ssl/TrustManagerFactory;", "init(Ljava/security/KeyStore;)V", (vm, self, a) -> {
      TrustManagerFactory tmf = (TrustManagerFactory) vm.bridge.toHost(self, TrustManagerFactory.class);
      KeyStore store = (KeyStore) vm.bridge.toHost(a[0], KeyStore.class);
      if (store == null && vm.net.hasTrust()) tmf.init(vm.net.mergedTrustStore());
      else tmf.init(store);
      return null;
    });
    t.on("Ljavax/net/ssl/SSLContext;", "getDefault()Ljavax/net/ssl/SSLContext;", (vm, self, a) ->
        vm.net.defaultSslContext());
    t.on("Ljavax/net/ssl/SSLContext;", "setDefault(Ljavax/net/ssl/SSLContext;)V", (vm, self, a) -> {
      vm.net.setDefaultSslContext((SSLContext) vm.bridge.toHost(a[0], SSLContext.class));
      return null;
    });
    t.on("Ljavax/net/ssl/SSLContext;", "init([Ljavax/net/ssl/KeyManager;[Ljavax/net/ssl/TrustManager;Ljava/security/SecureRandom;)V", (vm, self, a) -> {
      SSLContext ctx = (SSLContext) vm.bridge.toHost(self, SSLContext.class);
      KeyManager[] kms = (KeyManager[]) vm.bridge.toHost(a[0], KeyManager[].class);
      TrustManager[] tms = (TrustManager[]) vm.bridge.toHost(a[1], TrustManager[].class);
      SecureRandom sr = (SecureRandom) vm.bridge.toHost(a[2], SecureRandom.class);
      vm.net.initTls(ctx, kms, tms, sr);
      return null;
    });
    t.on("Ljavax/net/ssl/SSLSocketFactory;", "getDefault()Ljavax/net/SocketFactory;", (vm, self, a) ->
        vm.net.defaultSslSocketFactory());
    t.on("Ljavax/net/ssl/HttpsURLConnection;", "getDefaultSSLSocketFactory()Ljavax/net/ssl/SSLSocketFactory;", (vm, self, a) ->
        vm.net.defaultHttpsFactory());
    t.on("Ljavax/net/ssl/HttpsURLConnection;", "setDefaultSSLSocketFactory(Ljavax/net/ssl/SSLSocketFactory;)V", (vm, self, a) -> {
      vm.net.setDefaultHttpsFactory((SSLSocketFactory) vm.bridge.toHost(a[0], SSLSocketFactory.class));
      return null;
    });
  }

  private GuestSecurity() {}
}
