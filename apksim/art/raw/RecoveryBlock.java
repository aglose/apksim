package dev.apksim.art;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.InvalidKeyException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.ProviderException;
import java.security.Signature;
import java.security.SignatureException;
import java.security.cert.X509Certificate;
import java.util.regex.Pattern;
import sun.security.pkcs.PKCS7;
import sun.security.pkcs.PKCS9Attributes;
import sun.security.pkcs.SignerInfo;

/**
 * The signature block of an update package. The JDK's own PKCS #7 parser reads it, which is the one libcore has a copy
 * of, and MessageDigest and Signature check it. The JDK's SignerInfo verifies only a byte[], and a package can be larger
 * than the heap. So {@link #verify} has the steps of libcore's, in its order, over a stream.
 */
final class RecoveryBlock {
  // What a device's providers have. The JDK's know more, such as MD2, and must not accept what a device refuses.
  private static final Pattern DIGESTS = Pattern.compile("MD5|SHA(1|224|256|384|512)"),
      SIGNATURES = Pattern.compile("(MD5|SHA(1|224|256|384|512))withRSA|SHA(1|224|256|384|512)withECDSA|SHA(1|224|256)withDSA");

  private final PKCS7 block;
  private final X509Certificate[] certificates;
  private final SignerInfo[] signers;

  /** Reads the block that starts here. The package's footer follows it. */
  RecoveryBlock(byte[] bytes, int from) throws IOException {
    if (from < 0 || from > bytes.length) throw new IOException("Signature starts outside of the archive's comment");
    try {
      block = new PKCS7(new ByteArrayInputStream(bytes, from, bytes.length - from));
      certificates = block.getCertificates();
      signers = block.getSignerInfos();
    } catch (RuntimeException e) { // the parser's, for a malformed block
      throw new IOException("Error parsing PKCS7 block", e);
    }
  }

  /** The first certificate, or null. */
  X509Certificate certificate() { return certificates == null || certificates.length == 0 ? null : certificates[0]; }

  boolean signed() { return signers != null && signers.length != 0; }

  /** The certificate that the first signer names, or null when the block lacks it. */
  X509Certificate signer() throws IOException { return signers[0].getCertificate(block); }

  /** Whether the first signer signed the content. Exceptions of the content's reader that are unchecked pass through. */
  boolean verify(InputStream content) throws NoSuchAlgorithmException, SignatureException {
    SignerInfo signer = signers[0];
    try {
      String digest = signer.getDigestAlgorithmId().getName(), key = signer.getDigestEncryptionAlgorithmId().getName();
      PKCS9Attributes attributes = signer.getAuthenticatedAttributes();
      if (attributes != null) {
        // The signature is over the attributes, one of which is the content's digest.
        Object type = attributes.getAttributeValue("ContentType"), expected = attributes.getAttributeValue("MessageDigest");
        if (type == null || !type.equals(block.getContentInfo().getContentType()) || expected == null) return false;
        if (!DIGESTS.matcher(digest.replace("-", "")).matches()) throw new NoSuchAlgorithmException(digest + " MessageDigest not available");
        MessageDigest md = MessageDigest.getInstance(digest);
        byte[] buffer = new byte[16384];
        for (int n; (n = content.read(buffer)) >= 0;) md.update(buffer, 0, n);
        if (!MessageDigest.isEqual((byte[]) expected, md.digest())) return false;
        content = new ByteArrayInputStream(attributes.getDerEncoding());
      }
      // The key's algorithm may be written as a whole signature's. The digest is the signer's own in either case.
      int with = key.indexOf("with");
      if (with > 0) key = key.substring(with + 4);
      String algorithm = digest.replace("-", "") + "with" + (key.equals("EC") ? "ECDSA" : key);
      X509Certificate certificate = signer();
      if (certificate == null) return false;
      if (certificate.hasUnsupportedCriticalExtension()) throw new SignatureException("Certificate has unsupported critical extension(s)");
      boolean[] usage = certificate.getKeyUsage();
      if (usage != null && !usage[0] && !usage[1]) // neither digitalSignature nor nonRepudiation
        throw new SignatureException("Key usage restricted: cannot be used for digital signatures");
      if (!SIGNATURES.matcher(algorithm).matches()) throw new NoSuchAlgorithmException(algorithm + " Signature not available");
      Signature signature = Signature.getInstance(algorithm);
      signature.initVerify(certificate.getPublicKey());
      byte[] buffer = new byte[16384];
      for (int n; (n = content.read(buffer)) >= 0;) signature.update(buffer, 0, n);
      return signature.verify(signer.getEncryptedDigest());
    } catch (IOException e) {
      throw new SignatureException("IO error verifying signature:\n" + e.getMessage(), e);
    } catch (InvalidKeyException e) {
      throw new SignatureException("InvalidKey: " + e.getMessage(), e);
    } catch (ProviderException e) {
      throw new SignatureException("Error verifying signature", e);
    }
  }
}
