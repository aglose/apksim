package dev.apksim.net;

import java.net.Socket;
import java.security.GeneralSecurityException;
import java.security.KeyManagementException;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.security.cert.CertPathBuilderException;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.function.Consumer;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLContextSpi;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.SSLParameters;
import javax.net.ssl.SSLServerSocketFactory;
import javax.net.ssl.SSLSession;
import javax.net.ssl.SSLSessionContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509ExtendedTrustManager;
import javax.net.ssl.X509TrustManager;

/**
 * Hears of a TLS handshake that fails because nobody the app trusts has signed the server's certificate, for `network
 * failures` and the log (docs/internals/network.md "Certificate authorities"; both engines). The trust managers a TLS
 * context is made with are wrapped, so the JDK's TLS asks them through {@link #observe}'s: each decides as before, its
 * exception goes on as it is, and nothing but one more call happens when it accepts. What a trust manager of the app's
 * asks another one is not seen, only what it answers the handshake: one that lets in what the JDK's refused is no failure.
 */
public final class TlsTrust {
  private TlsTrust() {}

  /** The app the contexts are for. */
  public interface Owner {
    /** What an app gets that names no trust store; asked after a refusal only. */
    X509TrustManager platform() throws GeneralSecurityException;

    void refused(Refusal r);
  }

  /** [peer]: the server's name, or "" where the trust manager is not told (the port TLS knows may be a proxy's or the engine's); [platform]: the JDK's authorities were asked, not a store of the app's. */
  public record Refusal(String peer, String issuer, boolean platform) {
    /** One line for `network failures`. */
    public String line() {
      return (peer.isEmpty() ? "" : peer + " ") + "TLS handshake failed: the certificate's authority is not trusted"
          + (platform ? "" : " by the app's own trust manager") + ": " + issuer;
    }
  }

  /** The trust manager an app gets that names no store: the JDK's authorities, or those of javax.net.ssl.trustStore. */
  public static X509TrustManager ofJvm() throws GeneralSecurityException {
    TrustManagerFactory f = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    f.init((KeyStore) null);
    for (TrustManager t : f.getTrustManagers()) if (t instanceof X509TrustManager x) return x;
    throw new GeneralSecurityException("no X.509 trust manager");
  }

  /** `context.init(...)`, the trust managers observed (null: the JVM's). A context of another provider than the JDK's stays as it is: it may look at their class. */
  public static void init(SSLContext context, KeyManager[] keys, TrustManager[] trust, SecureRandom random, Owner owner) throws KeyManagementException {
    context.init(keys, context.getProvider().getName().equals("SunJSSE") ? observe(trust, owner) : trust, random);
  }

  private static TrustManager[] observe(TrustManager[] trust, Owner owner) {
    TrustManager[] out;
    try {
      out = trust == null ? new TrustManager[] {ofJvm()} : trust.clone();
    } catch (GeneralSecurityException e) {
      return trust;
    }
    for (int i = 0; i < out.length; i++) {
      // The JDK's TLS checks the server's name itself after a trust manager that is not told the socket: it must stay one.
      if (out[i] instanceof X509ExtendedTrustManager x) out[i] = new Extended(x, owner);
      else if (out[i] instanceof X509TrustManager x) out[i] = new Plain(x, owner);
    }
    return out;
  }

  /** A client's TLS of the JDK with [trust]'s authorities alone; [told] of its refusals. */
  public static SSLContext context(X509TrustManager trust, Consumer<Refusal> told) throws GeneralSecurityException {
    SSLContext c;
    try {
      c = SSLContext.getInstance("TLS", "SunJSSE");  // an app may put a provider of its own first
    } catch (GeneralSecurityException e) {
      c = SSLContext.getInstance("TLS");
    }
    init(c, null, new TrustManager[] {trust}, null, new Owner() {
      @Override public X509TrustManager platform() { return trust; }
      @Override public void refused(Refusal r) { told.accept(r); }
    });
    return c;
  }

  /** What SSLContext.getDefault() is for the app: the same as the JVM's (without a javax.net.ssl.keyStore), but [told] hears of refusals. It throws when that is another provider's. */
  public static SSLContext defaultContext(X509TrustManager trust, Consumer<Refusal> told) throws GeneralSecurityException {
    if (!SSLContext.getDefault().getProvider().getName().equals("SunJSSE")) throw new GeneralSecurityException("not the JDK's TLS");
    SSLContext c = context(trust, told);
    return new SSLContext(new SSLContextSpi() {
      @Override protected void engineInit(KeyManager[] k, TrustManager[] t, SecureRandom r) throws KeyManagementException {
        throw new KeyManagementException("Default SSLContext is initialized automatically");
      }
      @Override protected SSLSocketFactory engineGetSocketFactory() { return c.getSocketFactory(); }
      @Override protected SSLServerSocketFactory engineGetServerSocketFactory() { return c.getServerSocketFactory(); }
      @Override protected SSLEngine engineCreateSSLEngine() { return c.createSSLEngine(); }
      @Override protected SSLEngine engineCreateSSLEngine(String host, int port) { return c.createSSLEngine(host, port); }
      @Override protected SSLSessionContext engineGetServerSessionContext() { return c.getServerSessionContext(); }
      @Override protected SSLSessionContext engineGetClientSessionContext() { return c.getClientSessionContext(); }
      @Override protected SSLParameters engineGetDefaultSSLParameters() { return c.getDefaultSSLParameters(); }
      @Override protected SSLParameters engineGetSupportedSSLParameters() { return c.getSupportedSSLParameters(); }
    }, c.getProvider(), "Default") {};
  }

  /** The refusal [e] stands for, or null: a certificate that has expired, is for another name or is refused by the app's own rule (pinning) is none. */
  private static Refusal refusal(X509Certificate[] chain, CertificateException e, X509TrustManager by, Owner owner, SSLSession session) throws GeneralSecurityException {
    boolean noPath = false;
    Throwable t = e;
    for (int i = 0; t != null && i < 16; i++, t = t.getCause()) noPath |= t instanceof CertPathBuilderException;
    if (!noPath || chain == null || chain.length == 0) return null;
    // The authority that signed the last certificate the server sent, or what it signed itself.
    List<X509Certificate> path = new ArrayList<>(List.of(chain[0]));
    for (int i = 0; i < path.size(); i++) {
      for (X509Certificate c : chain) if (c.getSubjectX500Principal().equals(path.get(i).getIssuerX500Principal()) && !path.contains(c)) path.add(c);
    }
    X509Certificate top = path.get(path.size() - 1);
    Set<X509Certificate> platforms = issuers(owner.platform()), trusted = issuers(by);
    if (trusted.isEmpty()) trusted = platforms;  // it does not tell, as many that ask the platform's do not
    for (X509Certificate c : trusted) {
      // Known, whatever else the server sent above it: refused for something else.
      for (X509Certificate p : path) if (c.getSubjectX500Principal().equals(p.getIssuerX500Principal())) return null;
    }
    boolean platform = trusted.containsAll(platforms);
    // The server chose the name: nothing in it may end the line it is printed in.
    String issuer = top.getIssuerX500Principal().getName().replaceAll("\\p{C}", "?");
    String host = session == null ? null : session.getPeerHost();
    return new Refusal(host == null ? "" : host, issuer.length() > 120 ? issuer.substring(0, 120) + "..." : issuer, platform);
  }

  private static Set<X509Certificate> issuers(X509TrustManager t) {
    X509Certificate[] all = t.getAcceptedIssuers();
    return all == null ? Set.of() : new HashSet<>(Arrays.asList(all));
  }

  /** Tells the owner. Whatever goes wrong here, the app gets its trust manager's own exception. */
  private static CertificateException refused(X509Certificate[] chain, CertificateException e, X509TrustManager by, Owner owner, SSLSession session) {
    try {
      Refusal r = refusal(chain, e, by, owner, session);
      if (r != null) owner.refused(r);
    } catch (GeneralSecurityException | RuntimeException x) {
      // the app's trust manager failed when asked for its issuers, or the platform's could not be read
    }
    return e;
  }

  private static final class Plain implements X509TrustManager {
    private final X509TrustManager inner;
    private final Owner owner;

    Plain(X509TrustManager inner, Owner owner) {
      this.inner = inner;
      this.owner = owner;
    }

    @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException { inner.checkClientTrusted(chain, type); }
    @Override public X509Certificate[] getAcceptedIssuers() { return inner.getAcceptedIssuers(); }

    @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
      try {
        inner.checkServerTrusted(chain, type);
      } catch (CertificateException e) {
        throw refused(chain, e, inner, owner, null);
      }
    }
  }

  private static final class Extended extends X509ExtendedTrustManager {
    private final X509ExtendedTrustManager inner;
    private final Owner owner;

    Extended(X509ExtendedTrustManager inner, Owner owner) {
      this.inner = inner;
      this.owner = owner;
    }

    @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException { inner.checkClientTrusted(chain, type); }
    @Override public void checkClientTrusted(X509Certificate[] chain, String type, Socket s) throws CertificateException { inner.checkClientTrusted(chain, type, s); }
    @Override public void checkClientTrusted(X509Certificate[] chain, String type, SSLEngine s) throws CertificateException { inner.checkClientTrusted(chain, type, s); }
    @Override public X509Certificate[] getAcceptedIssuers() { return inner.getAcceptedIssuers(); }
    @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException { inner.checkServerTrusted(chain, type); }

    @Override public void checkServerTrusted(X509Certificate[] chain, String type, Socket s) throws CertificateException {
      try {
        inner.checkServerTrusted(chain, type, s);
      } catch (CertificateException e) {
        throw refused(chain, e, inner, owner, s instanceof SSLSocket t ? t.getHandshakeSession() : null);
      }
    }

    @Override public void checkServerTrusted(X509Certificate[] chain, String type, SSLEngine s) throws CertificateException {
      try {
        inner.checkServerTrusted(chain, type, s);
      } catch (CertificateException e) {
        throw refused(chain, e, inner, owner, s == null ? null : s.getHandshakeSession());
      }
    }
  }
}
