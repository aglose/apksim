package android.net.http;

import java.security.cert.X509Certificate;

/** What is wrong with a server's certificate: one or more of these. */
public class SslError {
  public static final int SSL_NOTYETVALID = 0, SSL_EXPIRED = 1, SSL_IDMISMATCH = 2, SSL_UNTRUSTED = 3, SSL_DATE_INVALID = 4, SSL_INVALID = 5;
  @Deprecated public static final int SSL_MAX_ERROR = 6;
  private int errors;
  private final SslCertificate certificate;
  private final String url;

  @Deprecated public SslError(int error, SslCertificate certificate) { this(error, certificate, ""); }
  @Deprecated public SslError(int error, X509Certificate certificate) { this(error, certificate, ""); }
  public SslError(int error, SslCertificate certificate, String url) {
    if (certificate == null || url == null) throw new AssertionError();
    addError(error);
    this.certificate = certificate;
    this.url = url;
  }
  public SslError(int error, X509Certificate certificate, String url) { this(error, new SslCertificate(certificate), url); }

  public SslCertificate getCertificate() { return certificate; }
  public String getUrl() { return url; }
  public boolean addError(int error) {
    boolean known = error >= 0 && error < SSL_MAX_ERROR;
    if (known) errors |= 1 << error;
    return known;
  }
  public boolean hasError(int error) { return error >= 0 && error < SSL_MAX_ERROR && (errors & 1 << error) != 0; }
  public int getPrimaryError() {
    for (int error = SSL_MAX_ERROR - 1; error >= 0; error--) if ((errors & 1 << error) != 0) return error;
    return -1;
  }
  @Override public String toString() { return "primary error: " + getPrimaryError() + " certificate: " + certificate + " on URL: " + url; }
}
