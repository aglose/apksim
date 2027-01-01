package android.net.http;

import android.os.Bundle;
import java.io.ByteArrayInputStream;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.text.ParseException;
import java.text.SimpleDateFormat;
import java.util.Date;

/** What a web page shows of its server's certificate. */
public class SslCertificate {
  private static final String FORMAT = "yyyy-MM-dd HH:mm:ssZ";
  private final DName to, by;
  private final Date from, until;
  private final X509Certificate x509;

  private SslCertificate(String to, String by, Date from, Date until, X509Certificate x509) {
    this.to = new DName(to);
    this.by = new DName(by);
    this.from = from == null ? null : (Date) from.clone();
    this.until = until == null ? null : (Date) until.clone();
    this.x509 = x509;
  }
  @Deprecated public SslCertificate(String issuedTo, String issuedBy, String validNotBefore, String validNotAfter) { this(issuedTo, issuedBy, date(validNotBefore), date(validNotAfter), null); }
  @Deprecated public SslCertificate(String issuedTo, String issuedBy, Date validNotBefore, Date validNotAfter) { this(issuedTo, issuedBy, validNotBefore, validNotAfter, null); }
  public SslCertificate(X509Certificate c) { this(c.getSubjectDN().getName(), c.getIssuerDN().getName(), c.getNotBefore(), c.getNotAfter(), c); }

  private static Date date(String text) {
    try { return new SimpleDateFormat(FORMAT).parse(text); } catch (ParseException e) { return null; }
  }
  private static String text(Date date) { return date == null ? "" : new SimpleDateFormat(FORMAT).format(date); }

  public static Bundle saveState(SslCertificate certificate) {
    if (certificate == null) return null;
    Bundle b = new Bundle();
    b.putString("issued-to", certificate.to.getDName());
    b.putString("issued-by", certificate.by.getDName());
    b.putString("valid-not-before", certificate.getValidNotBefore());
    b.putString("valid-not-after", certificate.getValidNotAfter());
    if (certificate.x509 != null) try { b.putByteArray("x509-certificate", certificate.x509.getEncoded()); } catch (CertificateException e) { /* then without it */ }
    return b;
  }
  public static SslCertificate restoreState(Bundle b) {
    if (b == null) return null;
    X509Certificate c = null;
    byte[] bytes = b.getByteArray("x509-certificate");
    if (bytes != null) try { c = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(bytes)); } catch (CertificateException e) { /* then without it */ }
    return new SslCertificate(b.getString("issued-to"), b.getString("issued-by"), date(b.getString("valid-not-before")), date(b.getString("valid-not-after")), c);
  }

  public Date getValidNotBeforeDate() { return from == null ? null : (Date) from.clone(); }
  @Deprecated public String getValidNotBefore() { return text(from); }
  public Date getValidNotAfterDate() { return until == null ? null : (Date) until.clone(); }
  @Deprecated public String getValidNotAfter() { return text(until); }
  public DName getIssuedTo() { return to; }
  public DName getIssuedBy() { return by; }
  public X509Certificate getX509Certificate() { return x509; }
  @Override public String toString() { return "Issued to: " + to.getDName() + ";\nIssued by: " + by.getDName() + ";\n"; }

  /** A name such as CN=example.org,O=Example. The first of a repeated part counts, the most specific. */
  public class DName {
    private final String all;
    private String cn, o, ou;
    public DName(String dName) {
      all = dName;
      if (dName == null) return;
      StringBuilder part = new StringBuilder();
      boolean quoted = false;
      for (int i = 0; i <= dName.length(); i++) {
        char c = i == dName.length() ? ',' : dName.charAt(i);
        if (c == '\\' && i + 1 < dName.length()) part.append(dName.charAt(++i));
        else if (c == '"') quoted = !quoted;
        else if (c == ',' && (!quoted || i == dName.length())) {
          String t = part.toString().trim();
          int at = t.indexOf('=');
          if (at > 0) switch (t.substring(0, at).trim().toUpperCase(java.util.Locale.ROOT)) {
            case "CN": if (cn == null) cn = t.substring(at + 1); break;
            case "O": if (o == null) o = t.substring(at + 1); break;
            case "OU": if (ou == null) ou = t.substring(at + 1); break;
            default:
          }
          part.setLength(0);
        } else part.append(c);
      }
    }
    public String getDName() { return all == null ? "" : all; }
    public String getCName() { return cn == null ? "" : cn; }
    public String getOName() { return o == null ? "" : o; }
    public String getUName() { return ou == null ? "" : ou; }
  }
}
