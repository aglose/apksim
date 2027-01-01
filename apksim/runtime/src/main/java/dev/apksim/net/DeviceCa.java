package dev.apksim.net;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.math.BigInteger;
import java.net.InetAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.NoSuchProviderException;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.PublicKey;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.Base64;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.X509ExtendedKeyManager;

/**
 * The certificate authority of a device session's network inspector (issue 707, docs/beam.md "The inspector on a
 * device"): one per Mac, kept in the agent's state folder (`ca.crt`, and `ca.p8`, its key, readable by its owner
 * alone), so a person installs it on a device once. {@link DeviceProxy} answers the app's TLS with a certificate this
 * CA issues for the name the app asked for; only an app that trusts user-installed CAs accepts it.
 *
 * <p>Certificates are written here as DER by hand (the JDK has no public API that makes one, and the agent runs with
 * apksim.jar alone): EC P-256 keys, ECDSA with SHA-256, and only the fields a TLS client checks.
 */
public final class DeviceCa {
  private final X509Certificate cert;
  private final PrivateKey key;
  private final KeyPair leafKeys;
  private final Map<String, X509Certificate> leaves = new ConcurrentHashMap<>();

  private DeviceCa(X509Certificate cert, PrivateKey key) throws GeneralSecurityException {
    this.cert = cert;
    this.key = key;
    this.leafKeys = keys();
  }

  /** The CA in `dir`, made on first use. Two callers at once keep the first one written. */
  public static DeviceCa ensure(Path dir) throws IOException {
    Path crt = dir.resolve("ca.crt"), p8 = dir.resolve("ca.p8");
    try {
      if (!Files.isRegularFile(crt) || !Files.isRegularFile(p8)) create(dir, crt, p8);
      X509Certificate c = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(Files.readAllBytes(crt)));
      PrivateKey k = KeyFactory.getInstance("EC").generatePrivate(new PKCS8EncodedKeySpec(Files.readAllBytes(p8)));
      // The pair must belong together: a key beside another certificate would sign leaves nothing accepts.
      Signature s = Signature.getInstance("SHA256withECDSA");
      s.initSign(k);
      s.update(new byte[] {1});
      byte[] sig = s.sign();
      s.initVerify(c.getPublicKey());
      s.update(new byte[] {1});
      if (!s.verify(sig)) throw new IOException("ca.crt and ca.p8 in " + dir + " do not belong together (remove both for a new CA)");
      return new DeviceCa(c, k);
    } catch (GeneralSecurityException e) {
      throw new IOException("the inspector's CA in " + dir + " cannot be read: " + e.getMessage(), e);
    }
  }

  /** A CA for one run, never on disk nor in a keychain: {@link PageProxy}'s, whose one client is told its leaves' key. */
  public static DeviceCa inMemory() throws IOException {
    try {
      KeyPair kp = keys();
      X509Certificate c = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(selfSigned("apksim page CA ", kp)));
      return new DeviceCa(c, kp.getPrivate());
    } catch (GeneralSecurityException e) {
      throw new IOException("no certificates can be made for pages: " + e.getMessage(), e);
    }
  }

  private static byte[] selfSigned(String called, KeyPair kp) throws GeneralSecurityException {
    byte[] id = new byte[4];
    new SecureRandom().nextBytes(id);
    byte[] name = name(called + java.util.HexFormat.of().formatHex(id));
    Instant now = Instant.now();
    return certificate(name, name, kp.getPublic(), kp.getPublic(), kp.getPrivate(), now.minusSeconds(86_400), now.plusSeconds(10L * 365 * 86_400), true, null);
  }

  private static synchronized void create(Path dir, Path crt, Path p8) throws IOException, GeneralSecurityException {
    Files.createDirectories(dir);
    try {
      Files.setPosixFilePermissions(dir, PosixFilePermissions.fromString("rwx------"));
    } catch (UnsupportedOperationException e) {
      // a file system without them
    }
    KeyPair kp = keys();
    // The name a person sees in the device's list of user certificates; the random part tells two Macs' CAs apart.
    byte[] der = selfSigned("apksim inspector CA ", kp);
    Path tk = Files.createTempFile(dir, "ca", ".p8.tmp"), tc = Files.createTempFile(dir, "ca", ".crt.tmp");
    try {
      try {
        Files.setPosixFilePermissions(tk, PosixFilePermissions.fromString("rw-------"));
      } catch (UnsupportedOperationException e) {
        // a file system without them
      }
      Files.write(tk, kp.getPrivate().getEncoded());
      Files.writeString(tc, pem(der));
      // The key first: a certificate without its key would be taken for a CA that cannot sign.
      Files.move(tk, p8, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
      Files.move(tc, crt, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
    } finally {
      Files.deleteIfExists(tk);
      Files.deleteIfExists(tc);
    }
  }

  private static KeyPair keys() throws GeneralSecurityException {
    KeyPairGenerator g = KeyPairGenerator.getInstance("EC");
    g.initialize(new ECGenParameterSpec("secp256r1"));
    return g.generateKeyPair();
  }

  public X509Certificate certificate() {
    return cert;
  }

  /** The CA's certificate as a PEM file's text: what is pushed to the device for its owner to install. */
  public String pem() {
    try {
      return pem(cert.getEncoded());
    } catch (GeneralSecurityException e) {
      throw new IllegalStateException(e);
    }
  }

  public static String pem(byte[] der) {
    return "-----BEGIN CERTIFICATE-----\n" + Base64.getMimeEncoder(64, new byte[] {'\n'}).encodeToString(der) + "\n-----END CERTIFICATE-----\n";
  }

  /**
   * The name Android files a user-installed CA under (`/data/misc/user/0/cacerts-added/HASH.0`): OpenSSL's old subject
   * hash, the first four bytes of the MD5 of the subject's DER, read little-endian.
   */
  public String subjectHashOld() {
    return subjectHashOld(cert);
  }

  /** The same for any certificate: what the system's own are named by too (DevicePaths.cacerts). */
  public static String subjectHashOld(X509Certificate cert) {
    try {
      byte[] d = MessageDigest.getInstance("MD5").digest(cert.getSubjectX500Principal().getEncoded());
      return String.format("%02x%02x%02x%02x", d[3] & 0xff, d[2] & 0xff, d[1] & 0xff, d[0] & 0xff);
    } catch (GeneralSecurityException e) {
      throw new IllegalStateException(e);
    }
  }

  /** The SHA-256 of the certificate, as a device's certificate screen shows it (for a person to compare). */
  public String fingerprint() {
    try {
      return java.util.HexFormat.ofDelimiter(":").withUpperCase().formatHex(MessageDigest.getInstance("SHA-256").digest(cert.getEncoded()));
    } catch (GeneralSecurityException e) {
      throw new IllegalStateException(e);
    }
  }

  PrivateKey leafKey() {
    return leafKeys.getPrivate();
  }

  /** The key in every leaf of this CA (one pair for all of them): what tells its leaves from a server's certificate. */
  public PublicKey leafPublicKey() {
    return leafKeys.getPublic();
  }

  /** TLS for the server's side of a connection, with a leaf for the name `names` has for its socket. */
  SSLContext serving(Map<Socket, String> names) throws GeneralSecurityException {
    SSLContext ctx;
    try {
      ctx = SSLContext.getInstance("TLS", "SunJSSE");  // the JDK's own: an app may put a provider of its own first
    } catch (NoSuchProviderException e) {
      ctx = SSLContext.getInstance("TLS");
    }
    ctx.init(new KeyManager[] {new Keys(names)}, null, null);
    return ctx;
  }

  /** A certificate for `host` (a DNS name or an address literal), issued by this CA; one per host, kept. */
  X509Certificate leaf(String host) throws GeneralSecurityException {
    X509Certificate have = leaves.get(host);
    if (have != null) return have;
    if (leaves.size() > 4096) leaves.clear();
    Instant now = Instant.now();
    // Under 398 days, which clients ask of a server certificate; a day back for a device whose clock runs behind.
    byte[] der = certificate(name(host.length() > 64 ? host.substring(0, 64) : host), cert.getSubjectX500Principal().getEncoded(), leafKeys.getPublic(),
        cert.getPublicKey(), key, now.minusSeconds(86_400), now.plusSeconds(180L * 86_400), false, host);
    X509Certificate c = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(der));
    leaves.put(host, c);
    return c;
  }

  /** The server side's key: one EC key, and a certificate for whatever name the connection asked for. */
  private final class Keys extends X509ExtendedKeyManager {
    private final Map<Socket, String> names;

    Keys(Map<Socket, String> names) {
      this.names = names;
    }

    @Override
    public String chooseServerAlias(String keyType, Principal[] issuers, Socket socket) {
      return "EC".equals(keyType) ? names.get(socket) : null;
    }

    @Override
    public X509Certificate[] getCertificateChain(String alias) {
      try {
        return new X509Certificate[] {leaf(alias), cert};
      } catch (GeneralSecurityException e) {
        return null;
      }
    }

    @Override
    public PrivateKey getPrivateKey(String alias) {
      return leafKey();
    }

    @Override
    public String[] getServerAliases(String keyType, Principal[] issuers) {
      return null;
    }

    @Override
    public String[] getClientAliases(String keyType, Principal[] issuers) {
      return null;
    }

    @Override
    public String chooseClientAlias(String[] keyType, Principal[] issuers, Socket socket) {
      return null;
    }
  }

  // ------------------------------------------------------------------ DER

  private static final String ECDSA_SHA256 = "1.2.840.10045.4.3.2";

  private static byte[] certificate(byte[] subject, byte[] issuer, PublicKey subjectKey, PublicKey issuerKey, PrivateKey signer,
      Instant from, Instant to, boolean ca, String host) throws GeneralSecurityException {
    byte[] serial = new byte[16];
    new SecureRandom().nextBytes(serial);
    serial[0] &= 0x7f;
    serial[0] |= 0x40;  // positive, and never shortened by a leading zero
    ByteArrayOutputStream ext = new ByteArrayOutputStream();
    put(ext, extension("2.5.29.19", true, seq(ca ? tlv(0x01, new byte[] {(byte) 0xff}) : new byte[0])));
    // keyCertSign and cRLSign for the CA; digitalSignature for a server's key.
    put(ext, extension("2.5.29.15", true, tlv(0x03, ca ? new byte[] {1, 0x06} : new byte[] {7, (byte) 0x80})));
    put(ext, extension("2.5.29.14", false, tlv(0x04, keyId(subjectKey))));
    put(ext, extension("2.5.29.35", false, seq(tlv(0x80, keyId(issuerKey)))));
    if (!ca) {
      put(ext, extension("2.5.29.37", false, seq(oid("1.3.6.1.5.5.7.3.1"))));
      put(ext, extension("2.5.29.17", false, seq(altName(host))));
    }
    byte[] tbs = seq(
        tlv(0xa0, tlv(0x02, new byte[] {2})),  // v3
        tlv(0x02, serial),
        seq(oid(ECDSA_SHA256)),
        issuer,
        seq(time(from), time(to)),
        subject,
        subjectKey.getEncoded(),
        tlv(0xa3, seq(ext.toByteArray())));
    Signature s = Signature.getInstance("SHA256withECDSA");
    s.initSign(signer);
    s.update(tbs);
    byte[] sig = s.sign();
    byte[] bits = new byte[sig.length + 1];
    System.arraycopy(sig, 0, bits, 1, sig.length);
    return seq(tbs, seq(oid(ECDSA_SHA256)), tlv(0x03, bits));
  }

  private static byte[] keyId(PublicKey k) throws GeneralSecurityException {
    return MessageDigest.getInstance("SHA-1").digest(k.getEncoded());
  }

  /** A subjectAltName entry: an address for an address literal (clients compare those by value), else a DNS name. */
  private static byte[] altName(String host) {
    try {
      InetAddress a = InetAddress.ofLiteral(host.startsWith("[") && host.endsWith("]") ? host.substring(1, host.length() - 1) : host);
      return tlv(0x87, a.getAddress());
    } catch (IllegalArgumentException notAnAddress) {
      return tlv(0x82, host.getBytes(StandardCharsets.US_ASCII));
    }
  }

  private static byte[] name(String commonName) {
    return seq(tlv(0x31, seq(oid("2.5.4.3"), tlv(0x0c, commonName.getBytes(StandardCharsets.UTF_8)))));
  }

  private static byte[] extension(String id, boolean critical, byte[] value) {
    return critical ? seq(oid(id), tlv(0x01, new byte[] {(byte) 0xff}), tlv(0x04, value)) : seq(oid(id), tlv(0x04, value));
  }

  private static byte[] time(Instant t) {
    return tlv(0x17, DateTimeFormatter.ofPattern("yyMMddHHmmss'Z'").withZone(ZoneOffset.UTC).format(t).getBytes(StandardCharsets.US_ASCII));
  }

  private static byte[] oid(String dotted) {
    String[] p = dotted.split("\\.");
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    b.write(Integer.parseInt(p[0]) * 40 + Integer.parseInt(p[1]));
    for (int i = 2; i < p.length; i++) {
      long v = Long.parseLong(p[i]);
      int n = 1;
      for (long x = v >>> 7; x != 0; x >>>= 7) n++;
      for (int j = n - 1; j >= 0; j--) b.write((int) ((v >>> (7 * j)) & 0x7f) | (j > 0 ? 0x80 : 0));
    }
    return tlv(0x06, b.toByteArray());
  }

  private static byte[] seq(byte[]... parts) {
    ByteArrayOutputStream b = new ByteArrayOutputStream();
    for (byte[] p : parts) put(b, p);
    return tlv(0x30, b.toByteArray());
  }

  private static void put(ByteArrayOutputStream b, byte[] p) {
    b.write(p, 0, p.length);
  }

  private static byte[] tlv(int tag, byte[] value) {
    ByteArrayOutputStream b = new ByteArrayOutputStream(value.length + 6);
    b.write(tag);
    if (value.length < 0x80) {
      b.write(value.length);
    } else {
      byte[] len = BigInteger.valueOf(value.length).toByteArray();
      int skip = len[0] == 0 ? 1 : 0;
      b.write(0x80 | (len.length - skip));
      b.write(len, skip, len.length - skip);
    }
    b.write(value, 0, value.length);
    return b.toByteArray();
  }
}
