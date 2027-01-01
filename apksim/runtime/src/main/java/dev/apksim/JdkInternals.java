package dev.apksim;

import android.app.ActivityThread;
import android.app.Application;
import android.net.InetAddresses;
import android.provider.Settings;
import android.util.Log;
import com.android.internal.org.bouncycastle.asn1.ASN1ObjectIdentifier;
import com.android.internal.org.bouncycastle.asn1.ASN1OctetString;
import com.android.internal.org.bouncycastle.asn1.cms.Attribute;
import com.android.internal.org.bouncycastle.asn1.cms.CMSAttributes;
import com.android.internal.org.bouncycastle.asn1.x509.AlgorithmIdentifier;
import com.android.internal.org.bouncycastle.asn1.x9.X9ObjectIdentifiers;
import com.android.internal.org.bouncycastle.cert.X509CertificateHolder;
import com.android.internal.org.bouncycastle.cms.CMSException;
import com.android.internal.org.bouncycastle.cms.CMSSignedData;
import com.android.internal.org.bouncycastle.cms.DefaultCMSSignatureAlgorithmNameGenerator;
import com.android.internal.org.bouncycastle.cms.SignerInformation;
import java.io.ByteArrayInputStream;
import java.io.FileDescriptor;
import java.io.IOException;
import java.io.InputStream;
import java.net.DatagramSocket;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.nio.ByteBuffer;
import java.security.InvalidKeyException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.Signature;
import java.security.SignatureException;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Enumeration;
import java.util.List;
import java.util.Locale;
import java.util.NoSuchElementException;
import java.util.zip.ZipEntry;
import javax.security.auth.x500.X500Principal;

/**
 * Stand-ins for the JDK-internal classes that framework code calls. On a device the framework and libcore's
 * {@code sun.*} classes are one boot class path; here they are the JDK's, in packages java.base does not export (or
 * with members libcore added, or gone), so a call threw IllegalAccessError. {@link FrameworkFlattener} rewrites the
 * framework's references to the classes in its {@code JDK_INTERNALS} to the ones here, which have the members the
 * framework uses, written on public API; so are members libcore added to public classes ({@code JDK_MEMBERS}), to the
 * static methods. It fails the build at a reference nobody has looked at.
 * docs/internals/robolectric-overrides.md "Stand-ins for the JDK classes the framework calls".
 */
public final class JdkInternals {
  private JdkInternals() {}

  /**
   * {@code java.text.DateFormat.is24Hour}, a field libcore added: the user's 12 or 24-hour setting, null for the
   * locale's own. ActivityThread sets it from this setting as a process starts and when it changes.
   */
  public static Boolean is24Hour() {
    Application app = ActivityThread.currentApplication();
    String setting = app == null ? null : Settings.System.getString(app.getContentResolver(), Settings.System.TIME_12_24);
    return setting == null ? null : (Boolean) setting.equals("24");
  }

  /** {@code InetAddress.getAllByNameOnNet}: every network is the Mac's, so the one lookup there is (NetResolver's). */
  public static InetAddress[] getAllByNameOnNet(String host, int netId) throws UnknownHostException {
    return InetAddress.getAllByName(host);
  }

  public static InetAddress getByNameOnNet(String host, int netId) throws UnknownHostException {
    return InetAddress.getByName(host);
  }

  /** {@code InetAddress.parseNumericAddress}: the address written out, never looked up (ShadowSimInetAddressUtils); none is the loopback one. */
  public static InetAddress parseNumericAddress(String address) {
    return address == null || address.isEmpty() ? InetAddresses.parseNumericAddress("::1") : InetAddresses.parseNumericAddress(address);
  }

  /** {@code DatagramSocket.getFileDescriptor$}: the JDK does not give it out, so one that is no open file. */
  public static FileDescriptor getFileDescriptor(DatagramSocket socket) {
    return new FileDescriptor();
  }

  /** {@code ByteBuffer.setAccessible}: MediaCodec makes a buffer the app has given back throw. Here it stays usable. */
  public static void setAccessible(ByteBuffer buffer, boolean accessible) {}

  /** {@code System.logI} and {@code logW}: libcore's way to logcat. */
  public static void logI(String message) {
    Log.i("System", message);
  }

  public static void logI(String message, Throwable e) {
    Log.i("System", message, e);
  }

  public static void logW(String message) {
    Log.w("System", message);
  }

  /** {@code ZipEntry.getDataOffset}: where the entry's data starts in the archive, of those StrictJarFile reads. */
  public static long getDataOffset(ZipEntry entry) {
    return ((ApkSignatures.Entry) entry).dataOffset;
  }

  /**
   * {@code sun.security.jca.Providers}: the APK verifier asks for the JDK's own signature providers while it checks a v1
   * signature, so that one an app installed is not asked. The PKCS7 below verifies with the default ones.
   */
  public static final class Providers {
    private Providers() {}

    public static Object startJarVerification() {
      return null;
    }

    public static void stopJarVerification(Object started) {}
  }

  /**
   * {@code sun.security.pkcs.PKCS7} as RecoverySystem.verifyPackage and the verifier of v1-signed APKs (StrictJarVerifier)
   * use it: a signed-data block, detached.
   */
  public static final class PKCS7 {
    private final CMSSignedData block;
    private final X509Certificate[] certificates;
    private final int signers;

    /** Reads one block; what follows it in the stream is left (a package's signature is followed by its footer). */
    public PKCS7(InputStream in) throws IOException {
      try {
        block = new CMSSignedData(in);
        CertificateFactory factory = CertificateFactory.getInstance("X.509");
        List<X509Certificate> all = new ArrayList<>();
        for (X509CertificateHolder holder : block.getCertificates().getMatches(null)) all.add(certificate(factory, holder));
        certificates = all.toArray(new X509Certificate[0]);
        signers = block.getSignerInfos().size();  // parsed only when asked for, so a malformed one throws here
      } catch (CMSException | CertificateException | RuntimeException e) {
        throw new IOException("Error parsing PKCS7 block", e);
      }
    }

    public PKCS7(byte[] block) throws IOException {
      this(new ByteArrayInputStream(block));
    }

    private static X509Certificate certificate(CertificateFactory factory, X509CertificateHolder holder)
        throws CertificateException, IOException {
      return (X509Certificate) factory.generateCertificate(new ByteArrayInputStream(holder.getEncoded()));
    }

    public X509Certificate[] getCertificates() {
      return certificates.clone();
    }

    public SignerInfo[] getSignerInfos() {
      SignerInfo[] infos = new SignerInfo[signers];
      for (int i = 0; i < signers; i++) infos[i] = new SignerInfo(i);
      return infos;
    }

    /** The signers that sign {@code content}, null if none does. */
    public SignerInfo[] verify(byte[] content) throws NoSuchAlgorithmException, SignatureException {
      List<SignerInfo> verified = new ArrayList<>();
      for (SignerInfo info : getSignerInfos()) {
        if (verify(info, new ByteArrayInputStream(content)) != null) verified.add(info);
      }
      return verified.isEmpty() ? null : verified.toArray(new SignerInfo[0]);
    }

    /** The certificate the signer names, null when the block has none. */
    private X509Certificate certificateOf(SignerInformation signer) throws CertificateException, IOException {
      for (X509Certificate c : certificates) {
        if (signer.getSID().match(new X509CertificateHolder(c.getEncoded()))) return c;
      }
      return null;
    }

    /**
     * {@code info} if it signs {@code content} with the key of the block's certificate it names, null if it does not:
     * libcore's contract and its steps, with its two checks of the certificate. Whether that certificate is trusted, or
     * still valid, is the caller's question there too. The content is read as it is digested: a package is larger than the
     * heap. What the stream throws unchecked is the caller's (RecoverySystem tells the app's progress listener from there).
     */
    public SignerInfo verify(SignerInfo info, InputStream content) throws NoSuchAlgorithmException, SignatureException {
      SignerInformation signer = signer(info);
      byte[] attributes, digest;
      X509Certificate certificate;
      String algorithm;
      try {
        attributes = signer.getEncodedSignedAttributes();
        digest = attributes == null ? null : signedDigest(signer);
        certificate = certificateOf(signer);
        algorithm = new SignatureNames().getSignatureName(signer.getDigestAlgorithmID(),
            new AlgorithmIdentifier(new ASN1ObjectIdentifier(signer.getEncryptionAlgOID())));
      } catch (CertificateException | IOException | RuntimeException e) {  // unchecked: Bouncy Castle's ASN.1 parser
        throw new SignatureException("Error verifying signature", e);
      }
      try {
        if (attributes != null) {
          // The signature is over the attributes, one of which is the content's digest.
          if (digest == null) return null;
          MessageDigest md = MessageDigest.getInstance(signer.getDigestAlgOID());
          feed(content, md::update);
          if (!MessageDigest.isEqual(digest, md.digest())) return null;
        }
        if (certificate == null) return null;
        if (certificate.hasUnsupportedCriticalExtension()) {
          throw new SignatureException("Certificate has unsupported critical extension(s)");
        }
        boolean[] usage = certificate.getKeyUsage();
        if (usage != null && !usage[0] && !usage[1]) {  // neither digitalSignature nor nonRepudiation
          throw new SignatureException("Key usage restricted: cannot be used for digital signatures");
        }
        Signature signature = Signature.getInstance(algorithm);
        signature.initVerify(certificate.getPublicKey());
        feed(attributes == null ? content : new ByteArrayInputStream(attributes), signature::update);
        return signature.verify(signer.getSignature()) ? info : null;
      } catch (InvalidKeyException | IOException e) {
        throw new SignatureException("Error verifying signature", e);
      }
    }

    private SignerInformation signer(SignerInfo info) {
      return new ArrayList<>(block.getSignerInfos().getSigners()).get(info.index);
    }

    /** The content's digest among the signed attributes, null when they lack it or are another content type's. */
    private byte[] signedDigest(SignerInformation signer) {
      Attribute type = signer.getSignedAttributes().get(CMSAttributes.contentType);
      Attribute digest = signer.getSignedAttributes().get(CMSAttributes.messageDigest);
      if (type == null || digest == null || !block.getSignedContentTypeOID().equals(type.getAttrValues().getObjectAt(0).toString())) return null;
      return ((ASN1OctetString) digest.getAttrValues().getObjectAt(0)).getOctets();
    }

    private interface Sink {
      void update(byte[] bytes, int offset, int count) throws SignatureException;
    }

    private static void feed(InputStream in, Sink sink) throws IOException, SignatureException {
      byte[] buffer = new byte[16384];
      for (int n; (n = in.read(buffer)) >= 0; ) sink.update(buffer, 0, n);
    }
  }

  /** Bouncy Castle's, and an EC key named as itself for its signature, as Google's apksigner writes it. libcore reads both. */
  private static final class SignatureNames extends DefaultCMSSignatureAlgorithmNameGenerator {
    SignatureNames() {
      setSigningEncryptionAlgorithmMapping(X9ObjectIdentifiers.id_ecPublicKey, "ECDSA");
    }
  }

  /** {@code sun.security.pkcs.SignerInfo}: which of its block's signers. */
  public static final class SignerInfo {
    private final int index;

    private SignerInfo(int index) {
      this.index = index;
    }

    /** The signer's certificate, then those of the block that issued it, each once; null when the signer's is not there. */
    public ArrayList<X509Certificate> getCertificateChain(PKCS7 block) throws IOException {
      try {
        X509Certificate last = block.certificateOf(block.signer(this));
        if (last == null) return null;
        ArrayList<X509Certificate> chain = new ArrayList<>(List.of(last));
        List<X509Certificate> others = new ArrayList<>(List.of(block.certificates));
        while (last != null && !last.getSubjectX500Principal().equals(last.getIssuerX500Principal())) {
          X500Principal issuer = last.getIssuerX500Principal();
          last = others.stream().filter(c -> c.getSubjectX500Principal().equals(issuer)).findFirst().orElse(null);
          if (last != null) {
            others.remove(last);
            chain.add(last);
          }
        }
        return chain;
      } catch (CertificateException e) {
        throw new IOException("Error parsing PKCS7 block", e);
      }
    }
  }

  /** {@code sun.util.locale.provider.CalendarDataUtility}: the method libcore added, for LocaleData. */
  public static final class CalendarDataUtility {
    private CalendarDataUtility() {}

    /** The first day of the week the locale's tag asks for ({@code -u-fw-mon}), else the locale's own. */
    public static int retrieveFirstDayOfWeek(Locale locale, int ofLocale) {
      String asked = locale.getUnicodeLocaleType("fw");
      if (asked == null) return ofLocale;
      return switch (asked.toLowerCase(Locale.ROOT)) {
        case "sun" -> Calendar.SUNDAY;
        case "mon" -> Calendar.MONDAY;
        case "tue" -> Calendar.TUESDAY;
        case "wed" -> Calendar.WEDNESDAY;
        case "thu" -> Calendar.THURSDAY;
        case "fri" -> Calendar.FRIDAY;
        case "sat" -> Calendar.SATURDAY;
        default -> ofLocale;
      };
    }
  }

  /** {@code sun.util.locale.LanguageTag}: the case BCP 47 gives a language and a region, for SimpleDateFormatData. */
  public static final class LanguageTag {
    private LanguageTag() {}

    public static String canonicalizeLanguage(String s) {
      return s.toLowerCase(Locale.ROOT);
    }

    public static String canonicalizeRegion(String s) {
      return s.toUpperCase(Locale.ROOT);
    }
  }

  /** {@code sun.misc.CompoundEnumeration}, gone from the JDK: several enumerations as one, for BaseDexClassLoader. */
  public static final class CompoundEnumeration<E> implements Enumeration<E> {
    private final Enumeration<E>[] parts;
    private int at;

    public CompoundEnumeration(Enumeration<E>[] parts) {
      this.parts = parts;
    }

    @Override
    public boolean hasMoreElements() {
      // A part is null where a shared library's loader failed to answer.
      while (at < parts.length && (parts[at] == null || !parts[at].hasMoreElements())) at++;
      return at < parts.length;
    }

    @Override
    public E nextElement() {
      if (!hasMoreElements()) throw new NoSuchElementException();
      return parts[at].nextElement();
    }
  }
}
