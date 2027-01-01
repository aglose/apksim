package dev.apksim;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.KeyStoreException;
import java.security.PublicKey;
import java.security.Signature;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.spec.ECGenParameterSpec;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.Collections;
import java.util.List;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Checks {@link SimKeyStore}'s {@link KeyStore.Entry} API (scripts/check-simkeystore.sh, on a plain JVM):
 * {@code getEntry(alias, null)}, {@code setEntry}, {@code entryInstanceOf}, alias overwrite transitions,
 * {@code load(LoadStoreParameter)}, certificate chains, {@code getCertificateAlias}, and persistence across reloads.
 */
final class SimKeyStoreCheck {
  private static int failed;

  private static void expect(String what, boolean ok) {
    System.out.println((ok ? "ok   " : "FAIL ") + what);
    if (!ok) failed++;
  }

  private static void fail(String what, Throwable t) {
    System.out.println("FAIL " + what + ": " + t);
    failed++;
  }

  private static Certificate fakeCert(PublicKey pub) {
    return new Certificate("X.509") {
      @Override
      public byte[] getEncoded() {
        return pub.getEncoded();
      }

      @Override
      public void verify(PublicKey key) {}

      @Override
      public void verify(PublicKey key, String sigProvider) {}

      @Override
      public String toString() {
        return "test cert for " + pub.getAlgorithm();
      }

      @Override
      public PublicKey getPublicKey() {
        return pub;
      }
    };
  }

  /** Two self-signed EC certificates made for this check, CN=standalone.example and CN=replacement.example. */
  private static final String STANDALONE =
      "MIIBUTCB+aADAgECAggBYN7YYgfvTTAKBggqhkjOPQQDAzAdMRswGQYDVQQDExJzdGFuZGFsb25lLmV4YW1wbGUwIBcNMjYxMjIx"
          + "MjEwNzI3WhgPMjEyNjExMjcyMTA3MjdaMB0xGzAZBgNVBAMTEnN0YW5kYWxvbmUuZXhhbXBsZTBZMBMGByqGSM49AgEGCCqGSM49"
          + "AwEHA0IABKXF/SUtO2ANZ5bvkCtbLK7A5L/gPkpXezwORJUtMMa75E8ioIhyKU6MMPsihX3Gf6Q1E+z5Ue5Xy3lK1+Yk8I+jITAf"
          + "MB0GA1UdDgQWBBRfaaE9gvUvPaPC1iCUylN/VLGkBjAKBggqhkjOPQQDAwNHADBEAiBpWhr+mgEWzvj9WyRteUPjvhLWS1ues036"
          + "5Sc495WdgAIgecDWNG5TTUg542cMDMRCrsEzmsvtLtZQq7NtI/UAbIo=";
  private static final String REPLACEMENT =
      "MIIBVDCB+6ADAgECAghTHu/t57OyaDAKBggqhkjOPQQDAzAeMRwwGgYDVQQDExNyZXBsYWNlbWVudC5leGFtcGxlMCAXDTI2MTIy"
          + "MTIxMDcyN1oYDzIxMjYxMTI3MjEwNzI3WjAeMRwwGgYDVQQDExNyZXBsYWNlbWVudC5leGFtcGxlMFkwEwYHKoZIzj0CAQYIKoZI"
          + "zj0DAQcDQgAEbNBdFEJEWtp5/80iK0TcxRqNmu2AKJp9HIoOekdrmHCzqYWsa31nzBNx45wmhKWftXkPgQXX2RJ75jI7zy33lKMh"
          + "MB8wHQYDVR0OBBYEFFHpQlEymA50fmu/Wgv5GmYgdn/iMAoGCCqGSM49BAMDA0gAMEUCIQDwaCpd7pc4FsKABqOa1Ge/zuwlB1Px"
          + "l54K7JZrddWeogIgWEMeH3aB9jSYRGilFeIGKcPYtG0DR67vS7ANadqfWa0=";

  private static Certificate x509(String base64) throws Exception {
    return CertificateFactory.getInstance("X.509")
        .generateCertificate(new ByteArrayInputStream(Base64.getDecoder().decode(base64)));
  }

  /** The certificate {@code base64} with {@code pub} in place of its own P-256 key; its signature no longer fits, which nothing here checks. */
  private static Certificate x509For(PublicKey pub, String base64) throws Exception {
    String der = new String(x509(base64).getEncoded(), StandardCharsets.ISO_8859_1);
    String own = new String(x509(base64).getPublicKey().getEncoded(), StandardCharsets.ISO_8859_1);
    String other = new String(pub.getEncoded(), StandardCharsets.ISO_8859_1);
    return x509(Base64.getEncoder().encodeToString(der.replace(own, other).getBytes(StandardCharsets.ISO_8859_1)));
  }

  /** Every way of asking gives {@code alias}'s private key the whole of {@code chain}, its own certificate first. */
  private static boolean hasChain(KeyStore ks, String alias, Certificate... chain) throws Exception {
    return ks.getEntry(alias, null) instanceof KeyStore.PrivateKeyEntry pe
        && Arrays.equals(pe.getCertificateChain(), chain)
        && Arrays.equals(ks.getCertificateChain(alias), chain)
        && chain[0].equals(ks.getCertificate(alias));
  }

  private interface KeyStoreCall {
    void run() throws Exception;
  }

  private static boolean refuses(KeyStoreCall call) throws Exception {
    try {
      call.run();
      return false;
    } catch (KeyStoreException expected) {
      return true;
    }
  }

  /** Even a delete of an absent alias used to save whatever subset the provider had managed to read. */
  private static void checkReadOnly(String why, KeyStore ks, Path backing, SecretKey key, Certificate cert)
      throws Exception {
    byte[] original = Files.readAllBytes(backing);
    var previous = ks.getKey("old_secret", null);
    expect(why + " refuses a key", refuses(() -> ks.setKeyEntry("new_key", key, null, null)));
    expect(why + " refuses a certificate", refuses(() -> ks.setCertificateEntry("new_cert", cert)));
    expect(why + " refuses deletion", refuses(() -> ks.deleteEntry("old_secret")));
    try {
      ks.store(OutputStream.nullOutputStream(), null);
      expect(why + " refuses an explicit save", false);
    } catch (IOException expected) {
      expect(why + " reports an incomplete load", expected.getMessage().contains("incomplete"));
    }
    expect(why + " leaves cached entries alone", !ks.containsAlias("new_key") && !ks.containsAlias("new_cert")
        && java.util.Objects.equals(previous, ks.getKey("old_secret", null)));
    expect(why + " leaves the file intact", Arrays.equals(original, Files.readAllBytes(backing)));
  }

  /** Every way of asking says {@code alias} is a trusted certificate, and gives back {@code cert} itself. */
  private static boolean isTrusted(KeyStore ks, String alias, Certificate cert) throws Exception {
    return ks.getEntry(alias, null) instanceof KeyStore.TrustedCertificateEntry te
        && te.getTrustedCertificate().equals(cert)
        && cert.equals(ks.getCertificate(alias))
        && ks.entryInstanceOf(alias, KeyStore.TrustedCertificateEntry.class)
        && ks.isCertificateEntry(alias)
        && !ks.isKeyEntry(alias)
        && ks.containsAlias(alias)
        && Collections.list(ks.aliases()).contains(alias);
  }

  public static void main(String[] args) throws Exception {
    Path dir = Files.createTempDirectory("simkeystore-check");
    Path backing = dir.resolve("apksim-keystore.properties");
    try {
    SimKeyStore.install();
    SimKeyStore.resetForTest(backing);

    KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
    ks.load(null);

    // 1. Missing alias
    try {
      expect("missing alias: getEntry returns null", ks.getEntry("missing", null) == null);
      expect("missing alias: entryInstanceOf is false",
          !ks.entryInstanceOf("missing", KeyStore.SecretKeyEntry.class)
              && !ks.entryInstanceOf("missing", KeyStore.PrivateKeyEntry.class)
              && !ks.entryInstanceOf("missing", KeyStore.TrustedCertificateEntry.class));
    } catch (Throwable t) {
      fail("missing alias checks", t);
    }

    // 2. SecretKeyEntry stored via setKeyEntry (same state KeyGenerator leaves), read with getEntry(alias, null)
    KeyGenerator aesGen = KeyGenerator.getInstance("AES");
    aesGen.init(256);
    SecretKey secret1 = aesGen.generateKey();
    ks.setKeyEntry("secret_via_key", secret1, null, null);
    SimKeyStore.resetForTest(backing);
    expect("a missing file can be created and reloaded", secret1.equals(ks.getKey("secret_via_key", null)));
    try {
      KeyStore.Entry e = ks.getEntry("secret_via_key", null);
      boolean ok = e instanceof KeyStore.SecretKeyEntry se
          && Arrays.equals(se.getSecretKey().getEncoded(), secret1.getEncoded());
      expect("getEntry(alias, null) returns SecretKeyEntry", ok);
      if (ok) {
        SecretKey k = ((KeyStore.SecretKeyEntry) e).getSecretKey();
        Cipher enc = Cipher.getInstance("AES/GCM/NoPadding");
        enc.init(Cipher.ENCRYPT_MODE, k);
        byte[] ct = enc.doFinal("secure-store-value".getBytes(StandardCharsets.UTF_8));
        Cipher dec = Cipher.getInstance("AES/GCM/NoPadding");
        dec.init(Cipher.DECRYPT_MODE, k, new GCMParameterSpec(128, enc.getIV()));
        expect("SecretKeyEntry key seals and unseals AES-GCM",
            "secure-store-value".equals(new String(dec.doFinal(ct), StandardCharsets.UTF_8)));
      }
    } catch (Throwable t) {
      fail("getEntry(alias, null) for SecretKeyEntry", t);
    }
    expect("entryInstanceOf matches SecretKeyEntry only",
        ks.entryInstanceOf("secret_via_key", KeyStore.SecretKeyEntry.class)
            && !ks.entryInstanceOf("secret_via_key", KeyStore.PrivateKeyEntry.class)
            && !ks.entryInstanceOf("secret_via_key", KeyStore.TrustedCertificateEntry.class));

    // 3. setEntry with null ProtectionParameter and with non-PasswordProtection ProtectionParameter (like Android KeyProtection)
    SecretKey secret2 = aesGen.generateKey();
    KeyStore.ProtectionParameter customParam = new KeyStore.ProtectionParameter() {};
    try {
      ks.setEntry("secret_via_entry", new KeyStore.SecretKeyEntry(secret2), null);
      KeyStore.Entry e = ks.getEntry("secret_via_entry", null);
      expect("setEntry(SecretKeyEntry, null) round-trips via getEntry(alias, null)",
          e instanceof KeyStore.SecretKeyEntry se
              && Arrays.equals(se.getSecretKey().getEncoded(), secret2.getEncoded()));
    } catch (Throwable t) {
      fail("setEntry(SecretKeyEntry, null)", t);
    }
    try {
      ks.setEntry("secret_via_custom_param", new KeyStore.SecretKeyEntry(secret2), customParam);
      KeyStore.Entry e = ks.getEntry("secret_via_custom_param", customParam);
      expect("setEntry/getEntry accept non-PasswordProtection parameter",
          e instanceof KeyStore.SecretKeyEntry se
              && Arrays.equals(se.getSecretKey().getEncoded(), secret2.getEncoded()));
    } catch (Throwable t) {
      fail("setEntry/getEntry with custom ProtectionParameter", t);
    }

    // 4. PrivateKeyEntry via setEntry(alias, entry, null) and getEntry(alias, null)
    KeyPairGenerator ecGen = KeyPairGenerator.getInstance("EC");
    ecGen.initialize(new ECGenParameterSpec("secp256r1"));
    KeyPair ecPair = ecGen.generateKeyPair();
    Certificate ecCert = x509For(ecPair.getPublic(), STANDALONE);
    Certificate renewedCert = x509For(ecPair.getPublic(), REPLACEMENT);  // the same key's next certificate
    Certificate[] ecChain = {ecCert, x509(REPLACEMENT)};
    try {
      ks.setEntry("ec_pair", new KeyStore.PrivateKeyEntry(ecPair.getPrivate(), ecChain), null);
      KeyStore.Entry e = ks.getEntry("ec_pair", null);
      boolean ok = e instanceof KeyStore.PrivateKeyEntry pe
          && Arrays.equals(pe.getPrivateKey().getEncoded(), ecPair.getPrivate().getEncoded())
          && pe.getCertificate() != null
          && Arrays.equals(pe.getCertificate().getPublicKey().getEncoded(), ecPair.getPublic().getEncoded());
      expect("setEntry/getEntry(alias, null) round-trips PrivateKeyEntry", ok);
      if (ok) {
        KeyStore.PrivateKeyEntry pe = (KeyStore.PrivateKeyEntry) e;
        byte[] payload = "signed-payload".getBytes(StandardCharsets.UTF_8);
        Signature signer = Signature.getInstance("SHA256withECDSA");
        signer.initSign(pe.getPrivateKey());
        signer.update(payload);
        byte[] sig = signer.sign();
        Signature verifier = Signature.getInstance("SHA256withECDSA");
        verifier.initVerify(pe.getCertificate().getPublicKey());
        verifier.update(payload);
        expect("PrivateKeyEntry signs and verifies with its certificate public key", verifier.verify(sig));
      }
      expect("entryInstanceOf matches PrivateKeyEntry only",
          !ks.entryInstanceOf("ec_pair", KeyStore.SecretKeyEntry.class)
              && ks.entryInstanceOf("ec_pair", KeyStore.PrivateKeyEntry.class)
              && !ks.entryInstanceOf("ec_pair", KeyStore.TrustedCertificateEntry.class));
      expect("a PrivateKeyEntry keeps its certificate chain", hasChain(ks, "ec_pair", ecChain));
      SimKeyStore.resetForTest(backing);
      expect("a PrivateKeyEntry's certificate chain survives a reload", hasChain(ks, "ec_pair", ecChain));
    } catch (Throwable t) {
      fail("PrivateKeyEntry setEntry/getEntry", t);
    }

    // 5. TrustedCertificateEntry via setEntry and getEntry(alias, null)
    Certificate trustedCert = x509(STANDALONE);
    Certificate replacementCert = x509(REPLACEMENT);
    try {
      ks.setEntry("trusted_cert", new KeyStore.TrustedCertificateEntry(trustedCert), null);
      expect("setEntry/getEntry(alias, null) round-trips TrustedCertificateEntry", isTrusted(ks, "trusted_cert", trustedCert));
      SimKeyStore.resetForTest(backing);  // before any other write, which would save this entry too
      expect("a standalone TrustedCertificateEntry survives a reload", isTrusted(ks, "trusted_cert", trustedCert));
      expect("entryInstanceOf matches TrustedCertificateEntry only",
          !ks.entryInstanceOf("trusted_cert", KeyStore.SecretKeyEntry.class)
              && !ks.entryInstanceOf("trusted_cert", KeyStore.PrivateKeyEntry.class)
              && ks.entryInstanceOf("trusted_cert", KeyStore.TrustedCertificateEntry.class));
    } catch (Throwable t) {
      fail("TrustedCertificateEntry setEntry/getEntry", t);
    }

    // 6. Overwriting an alias clears the previous entry kind cleanly (PrivateKey -> SecretKey -> TrustedCert)
    try {
      ks.setEntry("overwrite", new KeyStore.PrivateKeyEntry(ecPair.getPrivate(), new Certificate[] {ecCert}), null);
      ks.setEntry("overwrite", new KeyStore.SecretKeyEntry(secret1), null);
      expect("overwriting PrivateKeyEntry with SecretKeyEntry clears stale certificate",
          ks.getCertificate("overwrite") == null
              && ks.entryInstanceOf("overwrite", KeyStore.SecretKeyEntry.class)
              && !ks.entryInstanceOf("overwrite", KeyStore.PrivateKeyEntry.class)
              && ks.getEntry("overwrite", null) instanceof KeyStore.SecretKeyEntry);
      ks.setEntry("overwrite", new KeyStore.TrustedCertificateEntry(replacementCert), null);
      expect("overwriting SecretKeyEntry with TrustedCertificateEntry clears stale key",
          !ks.entryInstanceOf("overwrite", KeyStore.SecretKeyEntry.class) && isTrusted(ks, "overwrite", replacementCert));
      SimKeyStore.resetForTest(backing);
      expect("a TrustedCertificateEntry that replaced a key survives a reload", isTrusted(ks, "overwrite", replacementCert));
    } catch (Throwable t) {
      fail("alias overwrite transitions", t);
    }

    // setCertificateEntry replaces a certificate but, unlike setEntry, never a key
    Certificate unreadable = fakeCert(ecPair.getPublic());
    ks.setCertificateEntry("cert_via_set", trustedCert);
    expect("setCertificateEntry refuses a certificate that could not be read back and leaves the alias alone",
        refuses(() -> ks.setCertificateEntry("cert_via_set", unreadable)) && isTrusted(ks, "cert_via_set", trustedCert));
    ks.setCertificateEntry("cert_via_set", replacementCert);
    expect("setCertificateEntry replaces a certificate", isTrusted(ks, "cert_via_set", replacementCert));
    expect("setEntry refuses a certificate that could not be read back and leaves the key alone",
        refuses(() -> ks.setEntry("secret_via_key", new KeyStore.TrustedCertificateEntry(unreadable), null))
            && secret1.equals(ks.getKey("secret_via_key", null)));
    boolean refused = refuses(() -> ks.setCertificateEntry("secret_via_key", trustedCert))
        && refuses(() -> ks.setCertificateEntry("ec_pair", trustedCert));
    SimKeyStore.resetForTest(backing);
    expect("setCertificateEntry refuses an alias that holds a key and leaves the key alone",
        refused && secret1.equals(ks.getKey("secret_via_key", null)) && ks.getCertificate("secret_via_key") == null
            && ecPair.getPrivate().equals(ks.getKey("ec_pair", null))
            && ecPair.getPublic().equals(ks.getCertificate("ec_pair").getPublicKey()));
    expect("setKeyEntry refuses a chain that could not be read back and leaves the alias alone",
        refuses(() -> ks.setKeyEntry("secret_via_key", ecPair.getPrivate(), null, new Certificate[] {ecCert, unreadable}))
            && secret1.equals(ks.getKey("secret_via_key", null)) && ks.getCertificate("secret_via_key") == null);

    // 7. Unsupported entry type throws KeyStoreException
    boolean threwUnsupported = false;
    try {
      ks.setEntry("bad", new KeyStore.Entry() {}, null);
    } catch (KeyStoreException expected) {
      threwUnsupported = true;
    } catch (Throwable t) {
      fail("unsupported entry exception type", t);
    }
    expect("unsupported KeyStore.Entry throws KeyStoreException", threwUnsupported);

    // 8. PrivateKey stored via setKeyEntry, then read via getEntry(alias, null) and overwritten via setKeyEntry with a SecretKey
    ks.setKeyEntry("priv_via_key", ecPair.getPrivate(), null, new Certificate[] {ecCert});
    try {
      KeyStore.Entry e = ks.getEntry("priv_via_key", null);
      expect("getEntry(alias, null) returns PrivateKeyEntry stored via setKeyEntry",
          e instanceof KeyStore.PrivateKeyEntry pe
              && Arrays.equals(pe.getPrivateKey().getEncoded(), ecPair.getPrivate().getEncoded()));
    } catch (Throwable t) {
      fail("getEntry(alias, null) for PrivateKeyEntry stored via setKeyEntry", t);
    }
    ks.setKeyEntry("priv_via_key", secret1, null, null);
    expect("overwriting PrivateKey via setKeyEntry with SecretKey clears certificate and flips entryInstanceOf",
        ks.getCertificate("priv_via_key") == null
            && ks.entryInstanceOf("priv_via_key", KeyStore.SecretKeyEntry.class)
            && !ks.entryInstanceOf("priv_via_key", KeyStore.PrivateKeyEntry.class));

    // 9. load(LoadStoreParameter) accepts a parameter whose getProtectionParameter() is null (like AndroidKeyStoreLoadStoreParameter)
    try {
      ks.load(() -> null);
      expect("load(LoadStoreParameter) succeeds with null protection parameter", true);
    } catch (Throwable t) {
      fail("load(LoadStoreParameter)", t);
    }

    // 10. Reload from backing file preserves every entry kind, including a certificate that replaced a key and the reverse
    ks.setCertificateEntry("key_over_cert", trustedCert);
    ks.setKeyEntry("key_over_cert", secret1, null, null);
    SimKeyStore.resetForTest(backing);
    try {
      KeyStore.Entry reloadedSecret = ks.getEntry("secret_via_entry", null);
      KeyStore.Entry reloadedPrivate = ks.getEntry("ec_pair", null);
      expect("reload from disk restores SecretKeyEntry",
          reloadedSecret instanceof KeyStore.SecretKeyEntry se
              && Arrays.equals(se.getSecretKey().getEncoded(), secret2.getEncoded())
              && ks.entryInstanceOf("secret_via_entry", KeyStore.SecretKeyEntry.class));
      expect("reload from disk restores PrivateKeyEntry",
          reloadedPrivate instanceof KeyStore.PrivateKeyEntry pe
              && Arrays.equals(pe.getPrivateKey().getEncoded(), ecPair.getPrivate().getEncoded())
              && hasChain(ks, "ec_pair", ecChain)
              && ks.entryInstanceOf("ec_pair", KeyStore.PrivateKeyEntry.class));
      expect("reload from disk restores both trusted certificates after later writes",
          isTrusted(ks, "trusted_cert", trustedCert) && isTrusted(ks, "overwrite", replacementCert));
      expect("reload from disk restores the key that replaced a certificate",
          ks.getEntry("key_over_cert", null) instanceof KeyStore.SecretKeyEntry && ks.getCertificate("key_over_cert") == null);
    } catch (Throwable t) {
      fail("reload from disk", t);
    }

    // 11. deleteEntry clears getEntry and entryInstanceOf
    ks.deleteEntry("secret_via_entry");
    expect("deleteEntry clears getEntry and entryInstanceOf",
        ks.getEntry("secret_via_entry", null) == null
            && !ks.entryInstanceOf("secret_via_entry", KeyStore.SecretKeyEntry.class));
    ks.deleteEntry("trusted_cert");
    SimKeyStore.resetForTest(backing);
    expect("a deleted trusted certificate stays deleted after a reload",
        !ks.containsAlias("trusted_cert") && ks.getEntry("trusted_cert", null) == null && ks.getCertificate("trusted_cert") == null);

    // 12. getCertificateAlias finds the certificate itself, not another one for the same key; a key's own before a trusted one
    ks.setKeyEntry("renewed_pair", ecPair.getPrivate(), null, new Certificate[] {renewedCert});
    expect("getCertificateAlias tells two certificates for one key apart",
        "ec_pair".equals(ks.getCertificateAlias(ecCert)) && "renewed_pair".equals(ks.getCertificateAlias(renewedCert)));
    ks.setCertificateEntry("a_trusted_copy", renewedCert);
    expect("getCertificateAlias prefers a key to a trusted certificate", "renewed_pair".equals(ks.getCertificateAlias(renewedCert)));
    ks.deleteEntry("renewed_pair");
    expect("getCertificateAlias finds a trusted certificate", "a_trusted_copy".equals(ks.getCertificateAlias(renewedCert)));
    ks.deleteEntry("a_trusted_copy");
    expect("getCertificateAlias is null for a certificate the keystore lacks", ks.getCertificateAlias(renewedCert) == null);

    // 13. A save replaces the file: one cut short leaves the last whole file, which a reader that has it open still sees
    byte[] before = Files.readAllBytes(backing);
    try (InputStream open = Files.newInputStream(backing)) {
      ks.setKeyEntry("saved_beside", secret1, null, null);
      expect("a save leaves the previous file whole until the new one takes its place", Arrays.equals(open.readAllBytes(), before));
    }
    try (var files = Files.list(dir)) {
      expect("a save leaves no other file behind", files.toList().equals(List.of(backing)));
    }

    // 14. A file from before certificates were saved loads, and entries that cannot be read do not take the others along
    Base64.Encoder b64 = Base64.getEncoder();
    List<String> saved = List.of(  // as written before private keys had their certificates: a pair is two bare keys
        "old_secret=secret:AES:" + b64.encodeToString(secret1.getEncoded()),
        "old_pair=private:EC:" + b64.encodeToString(ecPair.getPrivate().getEncoded())
            + "," + b64.encodeToString(ecPair.getPublic().getEncoded()));
    List<String> damaged = List.of("bad_cert=cert:X.509:" + STANDALONE.substring(0, 100), "bad_secret=secret:AES:?", "bad_line=sec",
        saved.get(1).replace("old_pair", "bad_chain") + "," + STANDALONE.substring(0, 100),
        saved.get(1).replace("old_pair", "bad_pair").substring(0, saved.get(1).length() - 8));  // cut in the public half
    // A dangling link looks absent to Files.exists. A read error can also clear before the write.
    Files.delete(backing);
    Files.createSymbolicLink(backing, Path.of("missing"));
    SimKeyStore.resetForTest(backing);
    expect("a dangling link is not a missing file", refuses(() -> ks.deleteEntry("absent")) && Files.isSymbolicLink(backing));
    Files.delete(backing);
    Files.createDirectory(backing);
    SimKeyStore.resetForTest(backing);
    Files.delete(backing);
    Files.write(backing, saved);
    checkReadOnly("failed read", ks, backing, secret2, ecCert);
    Files.write(backing, List.of(saved.get(0), "broken=\\uXXXX"));
    SimKeyStore.resetForTest(backing);
    checkReadOnly("invalid properties", ks, backing, secret2, ecCert);
    Files.write(backing, List.of(saved.get(0), "future=unknown:type:AA=="));
    SimKeyStore.resetForTest(backing);
    expect("a known alias beside an unknown entry still loads", secret1.equals(ks.getKey("old_secret", null)));
    checkReadOnly("unknown entry", ks, backing, secret2, ecCert);
    // Finish on the healthy legacy file for the writes below.
    for (boolean withDamage : new boolean[] {true, false}) {
      List<String> lines = new ArrayList<>(saved);
      if (withDamage) lines.addAll(damaged);
      Files.write(backing, lines);
      SimKeyStore.resetForTest(backing);
      expect(withDamage ? "unreadable entries are skipped and the rest still load" : "a file without certificates still loads",
          Collections.list(ks.aliases()).equals(List.of("old_pair", "old_secret"))
              && ks.getEntry("old_secret", null) instanceof KeyStore.SecretKeyEntry
              && ks.getEntry("old_pair", null) instanceof KeyStore.PrivateKeyEntry);
      if (withDamage) checkReadOnly("bad entry", ks, backing, secret2, ecCert);
    }

    // 15. That pair, like one from KeyPairGenerator, has a stand-in certificate of its public key alone
    Certificate standIn = ks.getCertificate("old_pair");
    expect("getCertificateAlias finds a stand-in, also by a real certificate for its key",
        "old_pair".equals(ks.getCertificateAlias(standIn)) && "old_pair".equals(ks.getCertificateAlias(ecCert)));
    try {
      expect("getCertificateAlias is null for no certificate", ks.getCertificateAlias(null) == null);
    } catch (Throwable t) {
      fail("getCertificateAlias is null for no certificate", t);
    }
    expect("a stand-in at the head of a longer chain is refused, not kept without the rest",
        refuses(() -> ks.setKeyEntry("old_secret", ecPair.getPrivate(), null, new Certificate[] {standIn, replacementCert}))
            && ks.entryInstanceOf("old_secret", KeyStore.SecretKeyEntry.class));
    ks.setKeyEntry("pair_copy", ecPair.getPrivate(), null, new Certificate[] {standIn});
    ks.setCertificateEntry("cert_of_pair", standIn);
    SimKeyStore.resetForTest(backing);
    expect("reload from disk restores a key pair's own certificate, with its key and stored as trusted",
        hasChain(ks, "pair_copy", standIn) && isTrusted(ks, "cert_of_pair", standIn));
    expect("getCertificateAlias prefers a key to a trusted certificate by the public key too",
        "old_pair".equals(ks.getCertificateAlias(ecCert)));

    // 16. Shared mode (--processes declared) also refuses writes after an incomplete load or dangling link
    SimKeyStore.shared = true;
    try {
      Files.write(backing, List.of(saved.get(0), "future=unknown:type:AA=="));
      SimKeyStore.resetForTest(backing);
      checkReadOnly("shared unknown entry", ks, backing, secret2, ecCert);
      Files.write(backing, saved);
      SimKeyStore.resetForTest(backing);
      Files.delete(backing);
      Files.createSymbolicLink(backing, Path.of("missing"));
      expect("shared dangling link is refused without overwriting",
          refuses(() -> ks.setKeyEntry("new_key", secret2, null, null)) && Files.isSymbolicLink(backing));
    } finally {
      SimKeyStore.shared = false;
      Files.deleteIfExists(backing.resolveSibling(backing.getFileName() + ".lock"));
    }
    } finally {
      Files.deleteIfExists(backing);
      Files.deleteIfExists(dir);
    }
    System.out.println(failed == 0 ? "simkeystore check: all passed" : "simkeystore check: " + failed + " failed");
    System.exit(failed == 0 ? 0 : 1);
  }
}
