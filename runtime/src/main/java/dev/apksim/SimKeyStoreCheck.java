package dev.apksim;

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
import java.security.spec.ECGenParameterSpec;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Checks {@link SimKeyStore}'s {@link KeyStore.Entry} API (scripts/check-simkeystore.sh, on a plain JVM):
 * {@code getEntry(alias, null)}, {@code setEntry}, {@code entryInstanceOf}, alias overwrite transitions,
 * {@code load(LoadStoreParameter)}, and persistence across reloads.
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
    Certificate ecCert = fakeCert(ecPair.getPublic());
    try {
      ks.setEntry("ec_pair", new KeyStore.PrivateKeyEntry(ecPair.getPrivate(), new Certificate[] {ecCert}), null);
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
    } catch (Throwable t) {
      fail("PrivateKeyEntry setEntry/getEntry", t);
    }

    // 5. TrustedCertificateEntry via setEntry and getEntry(alias, null)
    KeyPair certPair = ecGen.generateKeyPair();
    Certificate trustedCert = fakeCert(certPair.getPublic());
    try {
      ks.setEntry("trusted_cert", new KeyStore.TrustedCertificateEntry(trustedCert), null);
      KeyStore.Entry e = ks.getEntry("trusted_cert", null);
      expect("setEntry/getEntry(alias, null) round-trips TrustedCertificateEntry",
          e instanceof KeyStore.TrustedCertificateEntry te
              && Arrays.equals(te.getTrustedCertificate().getPublicKey().getEncoded(), certPair.getPublic().getEncoded()));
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
      ks.setEntry("overwrite", new KeyStore.TrustedCertificateEntry(trustedCert), null);
      expect("overwriting SecretKeyEntry with TrustedCertificateEntry clears stale key",
          !ks.isKeyEntry("overwrite")
              && ks.isCertificateEntry("overwrite")
              && !ks.entryInstanceOf("overwrite", KeyStore.SecretKeyEntry.class)
              && ks.entryInstanceOf("overwrite", KeyStore.TrustedCertificateEntry.class)
              && ks.getEntry("overwrite", null) instanceof KeyStore.TrustedCertificateEntry);
    } catch (Throwable t) {
      fail("alias overwrite transitions", t);
    }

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

    // 10. Reload from backing file preserves SecretKeyEntry and PrivateKeyEntry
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
              && Arrays.equals(pe.getCertificate().getPublicKey().getEncoded(), ecPair.getPublic().getEncoded())
              && ks.entryInstanceOf("ec_pair", KeyStore.PrivateKeyEntry.class));
      expect("reload from disk does not resurrect key overwritten by cert",
          !ks.isKeyEntry("overwrite") && !ks.entryInstanceOf("overwrite", KeyStore.SecretKeyEntry.class));
    } catch (Throwable t) {
      fail("reload from disk", t);
    }

    // 11. deleteEntry clears getEntry and entryInstanceOf
    ks.deleteEntry("secret_via_entry");
    expect("deleteEntry clears getEntry and entryInstanceOf",
        ks.getEntry("secret_via_entry", null) == null
            && !ks.entryInstanceOf("secret_via_entry", KeyStore.SecretKeyEntry.class));
    } finally {
      Files.deleteIfExists(backing);
      Files.deleteIfExists(dir);
    }
    System.out.println(failed == 0 ? "simkeystore check: all passed" : "simkeystore check: " + failed + " failed");
    System.exit(failed == 0 ? 0 : 1);
  }
}
