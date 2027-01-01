package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.ByteArrayOutputStream;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.GeneralSecurityException;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.Signature;
import java.security.SignatureException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.List;
import java.util.function.IntConsumer;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

/**
 * RecoverySystem.verifyPackage. The blocks of the sample app's RecoverySystemTest, which OpenSSL made, and blocks signed
 * here for what those cannot show: a large package, progress, an interrupt, a forged signer and what a device refuses.
 */
public final class RecoveryTest {
  private static final Path SOURCE = Path.of("testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/RecoverySystemTest.kt");
  private static final String FILE = "Ljava/io/File;", LISTENER = "Landroid/os/RecoverySystem$ProgressListener;",
      SIGNATURE = "(" + FILE + LISTENER + FILE + ")V", FOLDER = "/data/user/0/fixture/";
  private static final String NO_FOOTER = "no signature in file (no footer)", BAD_FOOTER = "no signature in file (bad footer)",
      UNTRUSTED = "signature doesn't match any trusted key", CHANGED = "signature digest verification failed";
  // Object identifiers, encoded.
  private static final String SHA256 = "608648016503040201", SHA1 = "2b0e03021a", MD2 = "2a864886f70d0202", RSA = "2a864886f70d010101",
      PSS = "2a864886f70d01010a", SHA256_RSA = "2a864886f70d01010b", DATA = "2a864886f70d010701", SIGNED = "2a864886f70d010702",
      TYPE_ATTRIBUTE = "2a864886f70d010903", DIGEST_ATTRIBUTE = "2a864886f70d010904", USAGE = "551d0f", UNKNOWN = "2a030405";

  private static Vm vm;
  private static String fixtures;
  private static int serial;

  private static void expect(Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static byte[] fixture(String name) {
    Matcher m = Pattern.compile("const val " + name + " = \"\"\"([^\"]+)\"\"\"").matcher(fixtures);
    if (!m.find()) throw new AssertionError("no " + name);
    return Base64.getMimeDecoder().decode(m.group(1));
  }

  // ---- DER

  private static byte[] join(byte[]... parts) {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    for (byte[] part : parts) out.writeBytes(part);
    return out.toByteArray();
  }

  private static byte[] der(int tag, byte[]... parts) {
    byte[] body = join(parts);
    int n = body.length;
    byte[] head = n < 128 ? new byte[]{(byte) tag, (byte) n} : n < 256 ? new byte[]{(byte) tag, (byte) 0x81, (byte) n}
        : new byte[]{(byte) tag, (byte) 0x82, (byte) (n >> 8), (byte) n};
    return join(head, body);
  }

  private static byte[] seq(byte[]... parts) { return der(0x30, parts); }
  private static byte[] integer(long value) { return der(2, BigInteger.valueOf(value).toByteArray()); }
  private static byte[] oid(String hex) { return der(6, java.util.HexFormat.of().parseHex(hex)); }
  private static byte[] algorithm(String hex) { return seq(oid(hex), der(5)); }

  // ---- A key with a certificate, and what it signs

  private record Signer(KeyPair keys, long number, byte[] name, byte[] certificate) {
    static Signer make(byte[]... extensions) throws GeneralSecurityException {
      KeyPairGenerator generator = KeyPairGenerator.getInstance("RSA");
      generator.initialize(2048);
      return make(generator.generateKeyPair(), 1000 + ++serial, extensions);
    }

    static Signer make(KeyPair keys, long number, byte[]... extensions) throws GeneralSecurityException {
      byte[] name = seq(der(0x31, seq(oid("550403"), der(12, "apksim test".getBytes(StandardCharsets.US_ASCII)))));
      byte[] dates = seq(der(0x17, "200101000000Z".getBytes(StandardCharsets.US_ASCII)), der(0x17, "210101000000Z".getBytes(StandardCharsets.US_ASCII)));
      byte[] body = seq(der(0xa0, integer(2)), integer(number), algorithm(SHA256_RSA), name, dates, name, keys.getPublic().getEncoded(),
          extensions.length == 0 ? new byte[0] : der(0xa3, seq(extensions)));
      return new Signer(keys, number, name, seq(body, algorithm(SHA256_RSA), der(3, new byte[1], sign("SHA256withRSA", keys, body))));
    }

    static byte[] sign(String algorithm, KeyPair keys, byte[] data) throws GeneralSecurityException {
      Signature s = Signature.getInstance(algorithm);
      s.initSign(keys.getPrivate());
      s.update(data);
      return s.sign();
    }

    /** The signer's part of a block. */
    byte[] info(String digest, String key, byte[] attributes, byte[] signature) {
      return seq(integer(1), seq(name, integer(number)), algorithm(digest), attributes, algorithm(key), der(4, signature));
    }

    byte[] plain(byte[] content) throws GeneralSecurityException {
      return info(SHA256, RSA, new byte[0], sign("SHA256withRSA", keys, content));
    }
  }

  private static byte[] block(byte[] certificates, byte[]... infos) {
    return seq(oid(SIGNED), der(0xa0, seq(integer(1), der(0x31, algorithm(SHA256)), seq(oid(DATA)), certificates, der(0x31, infos))));
  }

  private static byte[] certificates(Signer... signers) {
    return der(0xa0, Arrays.stream(signers).map(Signer::certificate).toArray(byte[][]::new));
  }

  // ---- Guest files

  private static Object file(String name, byte[] bytes) {
    Object file = vm.storage.file(FOLDER + ++serial + name);
    try (var out = vm.storage.create(vm.storage.pathOf(file))) { out.write(bytes); }
    catch (IOException e) { throw new AssertionError(e); }
    return file;
  }

  private static Object trusted(byte[]... certificates) throws IOException {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (ZipOutputStream zip = new ZipOutputStream(bytes)) {
      for (byte[] certificate : certificates) {
        zip.putNextEntry(new ZipEntry(++serial + ".x509.pem"));
        zip.write(certificate);
      }
    }
    return file("certs.zip", bytes.toByteArray());
  }

  private static byte[] little(int value) { return new byte[]{(byte) value, (byte) (value >> 8)}; }

  /** The archive, whose own comment is empty, with a block in its comment. */
  private static byte[] signed(byte[] zip, byte[] block) {
    byte[] comment = join("signed by a test\0".getBytes(StandardCharsets.US_ASCII), block);
    return join(Arrays.copyOf(zip, zip.length - 2), little(comment.length + 6), comment, little(block.length + 6), new byte[]{-1, -1}, little(comment.length + 6));
  }

  private static Obj listener(IntConsumer heard) {
    Obj listener = new Obj(LISTENER);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onProgress(I)V"); }
      public Object call(Vm vm, String key, Object[] words) { heard.accept((int) words[1]); return null; }
    };
    return listener;
  }

  /** From 0 to 100. A slow machine hears of some in between, 100 among them, as 500 ms are over (issue 1793). */
  private static void reported(List<Integer> heard) {
    if (heard.size() < 2 || heard.get(0) != 0 || heard.get(heard.size() - 1) != 100 || !heard.equals(heard.stream().sorted().toList()))
      throw new AssertionError("expected progress from 0 to 100, got " + heard);
  }

  private static void verify(Object pkg, Object listener, Object certs) {
    vm.callStatic(Recovery.TYPE, "verifyPackage", SIGNATURE, pkg, listener, certs);
    if (Thread.currentThread().isInterrupted()) throw new AssertionError("still interrupted");
  }

  /** Its exact type and, unless null, its message. */
  private static void refused(Class<?> type, String message, Object pkg, Object certs) { refused(type, message, pkg, null, certs); }

  private static void refused(Class<?> type, String message, Object pkg, Object listener, Object certs) {
    try { verify(pkg, listener, certs); }
    catch (Vm.Thrown e) {
      if (!type.isInstance(e.value)) throw new AssertionError("expected " + type.getName(), e);
      if (message != null) expect(message, ((Throwable) e.value).getMessage());
      return;
    }
    throw new AssertionError("accepted, expected " + type.getName() + ": " + message);
  }

  private static Object pkg(byte[] bytes) { return file("update.zip", bytes); }

  // ---- What is checked

  private static void openssl() throws Exception {
    byte[] zip = fixture("ZIP"), rsa = fixture("RSA_CMS"), ec = fixture("EC_CMS");
    Object rsaCert = trusted(fixture("RSA_CERT")), ecCert = trusted(fixture("EC_CERT"));
    List<Integer> heard = new ArrayList<>();
    verify(pkg(signed(zip, rsa)), listener(heard::add), trusted(fixture("EC_CERT"), fixture("RSA_CERT")));
    reported(heard);
    verify(pkg(signed(zip, ec)), null, ecCert);
    verify(pkg(signed(zip, fixture("EXPIRED_CMS"))), null, trusted(fixture("EXPIRED_CERT")));
    refused(SignatureException.class, "Key usage restricted: cannot be used for digital signatures",
        pkg(signed(zip, fixture("CA_ONLY_CMS"))), trusted(fixture("CA_ONLY_CERT")));
    refused(SignatureException.class, UNTRUSTED, pkg(signed(zip, rsa)), ecCert);
    refused(SignatureException.class, UNTRUSTED, pkg(signed(zip, ec)), rsaCert);
    refused(SignatureException.class, UNTRUSTED, pkg(signed(zip, ec)), trusted());

    byte[] changed = zip.clone();
    changed[new String(zip, StandardCharsets.ISO_8859_1).indexOf("an update")] ^= 1;
    heard.clear();
    refused(SignatureException.class, CHANGED, pkg(signed(changed, rsa)), listener(heard::add), rsaCert);
    reported(heard); // told before the answer, as on a device
    refused(SignatureException.class, CHANGED, pkg(signed(changed, ec)), ecCert);
    byte[] signature = rsa.clone();
    signature[signature.length - 1]++;
    refused(SignatureException.class, CHANGED, pkg(signed(zip, signature)), rsaCert);
    byte[] malformed = ec.clone();
    malformed[malformed.length - 72]++; // the signature's own SEQUENCE
    refused(SignatureException.class, null, pkg(signed(zip, malformed)), ecCert);

    // Every byte that is signed counts, and every byte of the signature. The archive's comment and its length are not
    // signed, nor are some of the block's numbers. Whatever changes there, only what the method declares is thrown.
    for (String name : List.of("RSA_CMS", "EC_CMS")) {
      byte[] block = fixture(name), good = signed(zip, block);
      Object certs = name.equals("EC_CMS") ? ecCert : rsaCert;
      int end = good.length - 6, value = name.equals("EC_CMS") ? 72 : 256;
      for (int i = 0; i < good.length; i++) {
        byte[] bad = good.clone();
        bad[i] ^= 0x10;
        try { verify(pkg(bad), null, certs); }
        catch (Vm.Thrown e) {
          if (e.value instanceof IOException || e.value instanceof GeneralSecurityException) continue;
          throw new AssertionError(name + ", byte " + i, e);
        }
        if (i < zip.length - 2 || i >= end - value) throw new AssertionError(name + ": accepted a change of byte " + i);
      }
    }
  }

  private static void archives() throws Exception {
    byte[] zip = fixture("ZIP"), block = fixture("RSA_CMS"), good = signed(zip, block);
    Object certs = trusted(fixture("RSA_CERT"));
    refused(SignatureException.class, NO_FOOTER, pkg(zip), certs);
    refused(IOException.class, null, pkg(new byte[0]), certs);
    refused(IOException.class, null, pkg(new byte[5]), certs);
    refused(IOException.class, null, pkg(new byte[]{6, 0, -1, -1, 6, 0}), certs);
    byte[] moved = good.clone();
    moved[moved.length - 2]++; // the comment's size in the footer
    refused(SignatureException.class, BAD_FOOTER, pkg(moved), certs);
    byte[] second = join("PK\5\6".getBytes(StandardCharsets.US_ASCII), block);
    refused(SignatureException.class, "EOCD marker found after start of EOCD", pkg(signed(zip, second)), certs);
    byte[] outside = good.clone();
    outside[outside.length - 5] = 0x7f; // where the signature starts
    refused(IOException.class, null, pkg(outside), certs);
    refused(IOException.class, null, pkg(signed(zip, new byte[0])), certs);
    refused(IOException.class, null, pkg(signed(zip, new byte[300])), certs);
    refused(IOException.class, null, pkg(signed(zip, Arrays.copyOf(block, block.length / 2))), certs);

    refused(FileNotFoundException.class, null, vm.storage.file(FOLDER + "none.zip"), certs);
    refused(FileNotFoundException.class, null, pkg(good), vm.storage.file(FOLDER + "none.zip"));
    refused(FileNotFoundException.class, null, pkg(good), null); // there is no device's own list
    refused(IOException.class, null, pkg(good), pkg(new byte[100]));
    refused(GeneralSecurityException.class, null, pkg(good), trusted(new byte[]{1, 2, 3}));
    try { verify(null, null, certs); throw new AssertionError("accepted null"); }
    catch (NullPointerException e) { /* the app's as it is, as from an instruction (Interpreter.guest) */ }
  }

  private static void blocks() throws Exception {
    byte[] zip = fixture("ZIP"), content = Arrays.copyOf(zip, zip.length - 2);
    Signer ours = Signer.make(), other = Signer.make();
    Object certs = trusted(ours.certificate);
    verify(pkg(signed(zip, block(certificates(ours), ours.plain(content)))), null, certs);

    // The trusted certificate is public. Putting it ahead of one's own must not make one's own signature good.
    refused(SignatureException.class, UNTRUSTED, pkg(signed(zip, block(certificates(ours, other), other.plain(content)))), certs);
    refused(SignatureException.class, UNTRUSTED, pkg(signed(zip, block(certificates(other, ours), ours.plain(content)))), certs);
    verify(pkg(signed(zip, block(certificates(ours, other), other.plain(content)))), null, trusted(ours.certificate, other.certificate));
    // Nor may a certificate of another key take the trusted one's number.
    Signer posing = Signer.make(other.keys, ours.number);
    refused(SignatureException.class, UNTRUSTED, pkg(signed(zip, block(certificates(posing, ours), posing.plain(content)))), certs);
    refused(SignatureException.class, CHANGED, pkg(signed(zip, block(certificates(ours, posing), posing.plain(content)))), certs);
    refused(SignatureException.class, CHANGED, pkg(signed(zip, block(certificates(ours), other.plain(content)))), certs); // names no certificate here
    // Only the first signer counts.
    refused(SignatureException.class, CHANGED, pkg(signed(zip, block(certificates(ours), ours.plain(zip), ours.plain(content)))), certs);

    refused(SignatureException.class, "signature contains no certificates", pkg(signed(zip, block(new byte[0], ours.plain(content)))), certs);
    refused(SignatureException.class, "signature contains no signedData", pkg(signed(zip, block(certificates(ours)))), certs);

    byte[] type = seq(oid(TYPE_ATTRIBUTE), der(0x31, oid(DATA))), otherType = seq(oid(TYPE_ATTRIBUTE), der(0x31, oid(SIGNED)));
    byte[] digest = seq(oid(DIGEST_ATTRIBUTE), der(0x31, der(4, MessageDigest.getInstance("SHA-256").digest(content))));
    verify(attributes(zip, ours, type, digest), null, certs);
    refused(SignatureException.class, CHANGED, attributes(zip, ours, otherType, digest), certs);
    refused(SignatureException.class, null, attributes(zip, ours, type), certs); // signs no digest of the content
    byte[] wrong = digest.clone();
    wrong[wrong.length - 1]++;
    refused(SignatureException.class, CHANGED, attributes(zip, ours, type, wrong), certs);

    // Algorithms: SHA-1 is still a device's. MD2 and PSS under its own name are the JDK's alone.
    byte[] none = new byte[0];
    verify(pkg(signed(zip, block(certificates(ours), ours.info(SHA1, RSA, none, Signer.sign("SHA1withRSA", ours.keys, content))))), null, certs);
    verify(pkg(signed(zip, block(certificates(ours), ours.info(SHA256, SHA256_RSA, none, Signer.sign("SHA256withRSA", ours.keys, content))))), null, certs);
    refused(NoSuchAlgorithmException.class, null, pkg(signed(zip, block(certificates(ours), ours.info(MD2, RSA, none, Signer.sign("MD2withRSA", ours.keys, content))))), certs);
    refused(GeneralSecurityException.class, null, pkg(signed(zip, block(certificates(ours), ours.info(SHA256, PSS, none, new byte[256])))), certs);
    // The digest that the signer names is the one that counts.
    refused(SignatureException.class, CHANGED, pkg(signed(zip, block(certificates(ours), ours.info(SHA1, SHA256_RSA, none, Signer.sign("SHA256withRSA", ours.keys, content))))), certs);

    byte[] critical = der(1, new byte[]{-1});
    Signer strange = Signer.make(seq(oid(UNKNOWN), critical, der(4, der(5))));
    refused(SignatureException.class, "Certificate has unsupported critical extension(s)",
        pkg(signed(zip, block(certificates(strange), strange.plain(content)))), trusted(strange.certificate));
    Signer signing = Signer.make(seq(oid(USAGE), critical, der(4, der(3, new byte[]{7, (byte) 0x80}))));
    verify(pkg(signed(zip, block(certificates(signing), signing.plain(content)))), null, trusted(signing.certificate));
  }

  private static Object attributes(byte[] zip, Signer signer, byte[]... attributes) throws GeneralSecurityException {
    byte[] info = signer.info(SHA256, RSA, der(0xa0, attributes), Signer.sign("SHA256withRSA", signer.keys, der(0x31, attributes)));
    return pkg(signed(zip, block(certificates(signer), info)));
  }

  /** A package of 12 MB: how the listener hears of it, and an end from outside. */
  private static void progress() throws Exception {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (ZipOutputStream zip = new ZipOutputStream(bytes)) {
      zip.setLevel(0);
      zip.putNextEntry(new ZipEntry("payload.bin"));
      byte[] payload = new byte[12 << 20];
      new java.util.Random(1).nextBytes(payload);
      zip.write(payload);
    }
    byte[] zip = bytes.toByteArray();
    Signer ours = Signer.make();
    Object certs = trusted(ours.certificate), pkg = pkg(signed(zip, block(certificates(ours), ours.plain(Arrays.copyOf(zip, zip.length - 2)))));

    // Half a second passes with each call, so each new percentage is told, once.
    List<Integer> heard = new ArrayList<>();
    verify(pkg, listener(p -> { heard.add(p); vm.clockOffset += 501; }), certs);
    expect(102, heard.size()); // 100 at the end of the content, and once more when it is checked
    for (int i = 0; i < heard.size(); i++) expect(Math.min(i, 100), heard.get(i));
    // Less than half a second tells nothing in between.
    heard.clear();
    long before = System.currentTimeMillis();
    verify(pkg, listener(heard::add), certs);
    if (System.currentTimeMillis() - before <= 500) expect(List.of(0, 100), heard);

    IllegalStateException own = new IllegalStateException("the app's");
    for (int at : new int[]{0, 40, 100}) {
      try {
        verify(pkg, listener(p -> { vm.clockOffset += 501; if (p >= at) throw new Vm.Thrown(own); }), certs);
        throw new AssertionError("accepted");
      } catch (Vm.Thrown e) { if (e.value != own) throw e; }
    }

    heard.clear();
    refused(SignatureException.class, "verification was interrupted", pkg, listener(p -> {
      heard.add(p);
      vm.clockOffset += 501;
      if (p == 30) Thread.currentThread().interrupt();
    }), certs);
    expect(32, heard.size());
    expect(100, heard.get(31));
    if (Thread.interrupted()) throw new AssertionError("the flag is still set");
    Thread.currentThread().interrupt(); // before the call
    refused(SignatureException.class, "verification was interrupted", pkg, certs);
    if (Thread.interrupted()) throw new AssertionError("the flag is still set");
    verify(pkg, null, certs);

    var node = GuestFiles.class.getDeclaredMethod("node", String.class);
    node.setAccessible(true);
    expect(0, ((GuestFiles.Node) node.invoke(vm.storage, vm.storage.pathOf(pkg))).handles); // every way out has closed it
  }

  public static void main(String[] args) throws Exception {
    fixtures = Files.readString(SOURCE);
    vm = VmTest.vm();
    try (var threads = vm.threads) {
      openssl();
      archives();
      blocks();
      progress();
    }
    System.out.println("recovery package checks passed");
  }
}
