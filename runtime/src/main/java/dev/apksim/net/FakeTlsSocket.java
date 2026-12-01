package dev.apksim.net;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.SocketAddress;
import java.net.SocketException;
import java.nio.charset.StandardCharsets;
import java.security.Principal;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;
import javax.net.ssl.HandshakeCompletedEvent;
import javax.net.ssl.HandshakeCompletedListener;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLHandshakeException;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSession;
import javax.net.ssl.SSLSessionContext;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;

/**
 * A TLS socket that does no TLS, over a connection to apksim's network engine (record and replay). Its handshake asks
 * the engine for the server's certificates (recorded, or fetched from the real server while recording) and reports
 * a TLS 1.3 session with them, so the client's hostname check and certificate pins see the real chain; its bytes
 * then reach the engine in plain text, where HTTP is readable. No ALPN protocol, so clients speak HTTP/1.1. A client that
 * offers h2 alone (gRPC, HTTP/2-only servers) gets what the server picks, and the engine speaks HTTP/2 with it
 * ({@link EngineH2}) while an inspector rule concerns the host; otherwise its connection becomes an opaque tunnel (the
 * engine relays the bytes, as it does when it only shapes the network) and the real TLS handshake runs over it. Not
 * while replaying, where there is no server.
 */
public final class FakeTlsSocket extends SSLSocket {
  private static String[] defaultSuites;
  private static final String[] PROTOCOLS = {"TLSv1.3", "TLSv1.2"};

  private final java.net.Socket raw;
  private final String host;
  private final int port;
  private final boolean autoClose;
  private final List<HandshakeCompletedListener> listeners = new CopyOnWriteArrayList<>();
  private String[] suites;
  private String[] protocols = PROTOCOLS.clone();
  /** Whether the app narrowed them: only then do they go to the real handshake (else the factory's defaults hold). */
  private boolean suitesSet, protocolsSet;
  private boolean clientMode = true;
  private boolean need, want, create = true;
  private volatile SSLSession session;
  /** The real TLS socket over the tunnel, when the client offered h2. */
  private volatile SSLSocket real;
  /** The check of the server's name the app asked its socket for, if any. */
  private volatile String endpointId;
  /** What the engine agreed with the server for a client that offered h2 ("": nothing). */
  private volatile String alpn = "";
  private volatile String[] appProtocols = new String[0];
  private volatile boolean closed;
  /** How the app configured this socket's TLS extensions (ALPN setters and the Android-platform calls), for the handshake's log line. */
  private final java.util.Set<String> configured = java.util.concurrent.ConcurrentHashMap.newKeySet();
  /** Handshake lines already logged: one per host, port and offer. */
  private static final java.util.Set<String> OFFERS = java.util.concurrent.ConcurrentHashMap.newKeySet();

  /** The app's own TLS (its factory: its trust manager, pins in it, client certificates), for the real handshake. */
  private final SSLSocketFactory appTls;

  FakeTlsSocket(java.net.Socket raw, String host, int port, boolean autoClose) {
    this(raw, host, port, autoClose, null);
  }

  FakeTlsSocket(java.net.Socket raw, String host, int port, boolean autoClose, SSLSocketFactory appTls) {
    this.appTls = appTls;
    this.raw = raw;
    this.host = host;
    this.port = port;
    this.autoClose = autoClose;
    this.suites = enabledByDefault();
  }

  private static String[] enabledDefault;

  /** The suites a JDK socket starts with enabled (the supported list also holds ones it leaves off: NULL, anon). */
  private static synchronized String[] enabledByDefault() {
    if (enabledDefault == null) {
      try {
        enabledDefault = SSLContext.getDefault().getDefaultSSLParameters().getCipherSuites();
      } catch (Exception e) {
        enabledDefault = supported();
      }
    }
    return enabledDefault.clone();
  }

  private static synchronized String[] supported() {
    if (defaultSuites == null) {
      try {
        defaultSuites = SSLContext.getDefault().getSupportedSSLParameters().getCipherSuites();
      } catch (Exception e) {
        defaultSuites = new String[] {"TLS_AES_128_GCM_SHA256", "TLS_AES_256_GCM_SHA384", "TLS_CHACHA20_POLY1305_SHA256",
            "TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256", "TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256"};
      }
    }
    return defaultSuites.clone();
  }

  @Override
  public synchronized void startHandshake() throws IOException {
    if (session != null) return;
    if (closed) throw new SocketException("Socket is closed");
    OutputStream out = raw.getOutputStream();
    boolean offersH2 = Net.mode != Net.Mode.REPLAY && java.util.Arrays.asList(appProtocols).contains("h2")
        && !java.util.Arrays.asList(appProtocols).contains("http/1.1");
    // The engine is in this process: the app's factory goes to it by a token, for the handshake with the server, and
    // the protocols and cipher suites the app enabled on this socket go along, to hold there too.
    if (!offersH2 && java.util.Arrays.asList(appProtocols).contains("h2") && !java.util.Arrays.asList(appProtocols).contains("http/1.1")
        && Net.mode == Net.Mode.REPLAY) {
      Net.log("network: " + host + ":" + port + " offers h2 only, but replaying answers without ALPN: an HTTP/2-only client will fail");
    }
    logOffer(offersH2);
    String token = appTls == null ? "-" : Net.lendTls(appTls);
    out.write(("APKSIM-TLS " + host + " " + token + " " + (protocolsSet ? String.join(",", protocols) : "-") + " "
        + (suitesSet ? String.join(",", suites) : "-") + (offersH2 ? " h2=" + String.join(",", appProtocols) + (endpointId == null || endpointId.isEmpty() ? "" : " id=HTTPS") : "") + "\r\n").getBytes(StandardCharsets.ISO_8859_1));
    out.flush();
    String reply = Net.readLine(raw.getInputStream());
    if (reply == null) throw new SSLHandshakeException("Connection closed by peer");
    if (reply.equals("TUNNEL")) {
      tunnelHandshake();
      return;
    }
    if (reply.startsWith("ERR ")) {
      IOException e = Net.exception(reply.substring(4), true);
      throw e instanceof javax.net.ssl.SSLException ? e : new SSLHandshakeException(e.getMessage());
    }
    List<X509Certificate> chain = new ArrayList<>();
    // "OK p=PROTOCOL c=SUITE CERT,CERT...": what was negotiated (with the server, or as replaying would have), then
    // the server's chain.
    String certs = "";
    String protocol = "TLSv1.3", suite = "TLS_AES_128_GCM_SHA256";
    for (String part : reply.substring(2).trim().split(" ")) {
      if (part.startsWith("p=")) protocol = part.substring(2);
      else if (part.startsWith("a=")) alpn = part.substring(2);
      else if (part.startsWith("c=")) suite = part.substring(2);
      else if (!part.isEmpty()) certs = part;
    }
    if (!certs.isEmpty()) {
      try {
        CertificateFactory cf = CertificateFactory.getInstance("X.509");
        for (String c : certs.split(",")) {
          chain.add((X509Certificate) cf.generateCertificate(new ByteArrayInputStream(Base64.getDecoder().decode(c))));
        }
      } catch (Exception e) {
        chain.clear();
      }
    }
    if (chain.isEmpty()) chain.add(new PlaceholderCertificate(host));
    session = new Session(chain.toArray(new X509Certificate[0]), protocol, suite);
    HandshakeCompletedEvent ev = new HandshakeCompletedEvent(this, session);
    for (HandshakeCompletedListener l : listeners) l.handshakeCompleted(ev);
  }

  /**
   * Every TLS handshake's ALPN offer (none, h2, h2 + http/1.1), once per host, port and offer, with the calls the app made to
   * set it up: an app whose client offers nothing here while it speaks h2 on a device took a path this socket does not
   * see (issue 395), and the line shows which calls it did make.
   */
  private void logOffer(boolean offersH2) {
    String offer = appProtocols.length == 0 ? "none" : String.join(",", appProtocols);
    String how = Net.mode == Net.Mode.REPLAY ? "answered from the recording"
        : offersH2 ? "HTTP/2 alone" : "captured as HTTP/1.1";
    String calls = configured.isEmpty() ? "none" : String.join(", ", new java.util.TreeSet<>(configured));
    if (!OFFERS.add(host + ":" + port + " " + offer + " " + calls)) return;
    Net.log("network: " + host + ":" + port + " TLS handshake offers ALPN " + offer + " (" + how + "); socket setter calls: " + calls);
  }

  /** The real handshake with the server, over the bytes the engine relays untouched. */
  private void tunnelHandshake() throws IOException {
    SSLSocketFactory f = appTls != null ? appTls : (SSLSocketFactory) SSLSocketFactory.getDefault();
    SSLSocket s;
    // A factory of the app's that wraps another reaches Net.createSocket again with this raw socket: it must get a real one.
    Net.tunnelling.set(raw);
    try {
      s = (SSLSocket) f.createSocket(raw, host, port, autoClose);
    } catch (IOException | RuntimeException e) {
      Net.log("network: " + host + ":" + port + " h2 tunnel: " + f.getClass().getName() + " could not layer TLS on "
          + raw.getClass().getName() + ": " + e);
      closed = true;
      throw e;
    } finally {
      Net.tunnelling.remove();
    }
    try {
      tunnelHandshake(s);
    } catch (IOException | RuntimeException e) {
      Net.log("network: " + host + ":" + port + " h2 tunnel handshake failed: " + e);
      closed = true;
      try { s.close(); } catch (IOException ignored) {}
      throw e;
    }
  }

  private void tunnelHandshake(SSLSocket s) throws IOException {
    javax.net.ssl.SSLParameters params = s.getSSLParameters();
    // Only what the real socket supports: this socket's defaults are the JDK's, which an app reads back and sets (OkHttp, gRPC
    // do), and a provider's socket such as Conscrypt's throws on a suite it lacks (issue 387). None left: its own defaults.
    if (protocolsSet) {
      String[] ok = keepSupported(protocols, s.getSupportedProtocols());
      if (ok.length != protocols.length && DROPPED.add(host + ":" + port + " protocols")) Net.log("network: " + host + ":" + port + " h2 tunnel: protocols the real socket lacks dropped"
          + (ok.length == 0 ? " (its defaults used)" : ""));
      if (ok.length > 0) params.setProtocols(ok);
    }
    if (suitesSet) {
      String[] ok = keepSupported(suites, s.getSupportedCipherSuites());
      if (ok.length != suites.length && DROPPED.add(host + ":" + port + " suites")) Net.log("network: " + host + ":" + port + " h2 tunnel: cipher suites the real socket lacks dropped"
          + (ok.length == 0 ? " (its defaults used)" : ""));
      if (ok.length > 0) params.setCipherSuites(ok);
    }
    params.setApplicationProtocols(appProtocols);
    if (endpointId != null && !endpointId.isEmpty()) params.setEndpointIdentificationAlgorithm(endpointId);
    s.setSSLParameters(params);
    s.startHandshake();
    real = s;
    session = s.getSession();
    // The real TLS is the app's, end to end: what it carries is read by the tap, as on a connection made directly.
    if (Tap.on) Tap.connected(this, host, port, -1);
    HandshakeCompletedEvent ev = new HandshakeCompletedEvent(this, session);
    for (HandshakeCompletedListener l : listeners) l.handshakeCompleted(ev);
  }

  /** Hosts whose tunnel dropped protocols or suites, each logged once. */
  private static final java.util.Set<String> DROPPED = java.util.concurrent.ConcurrentHashMap.newKeySet();

  private static String[] keepSupported(String[] wanted, String[] supported) {
    java.util.Set<String> has = new java.util.HashSet<>(java.util.Arrays.asList(supported));
    return java.util.Arrays.stream(wanted).filter(has::contains).toArray(String[]::new);
  }

  @Override
  public javax.net.ssl.SSLParameters getSSLParameters() {
    javax.net.ssl.SSLParameters p = super.getSSLParameters();
    p.setApplicationProtocols(appProtocols);
    p.setEndpointIdentificationAlgorithm(endpointId);
    return p;
  }

  @Override
  public void setSSLParameters(javax.net.ssl.SSLParameters p) {
    super.setSSLParameters(p);
    endpointId = p.getEndpointIdentificationAlgorithm();
    String[] a = p.getApplicationProtocols();
    appProtocols = a == null ? new String[0] : a.clone();
    configured.add("setSSLParameters");
  }

  // Conscrypt's own socket classes (Android's built in one too) take the list as an array; apps that find the socket class's
  // methods by reflection (OkHttp's Android adapters) call these.
  public void setApplicationProtocols(String[] protocols) {
    appProtocols = protocols == null ? new String[0] : protocols.clone();
    configured.add("setApplicationProtocols");
  }

  public String[] getApplicationProtocols() {
    return appProtocols.clone();
  }

  // What Conscrypt's sockets have and gRPC's Android negotiator looks for by reflection.
  public void setAlpnProtocols(byte[] list) {
    List<String> out = new ArrayList<>();
    for (int i = 0; i < list.length; ) {
      int n = list[i++] & 0xff;
      if (i + n > list.length) break;
      out.add(new String(list, i, n, StandardCharsets.ISO_8859_1));
      i += n;
    }
    appProtocols = out.toArray(new String[0]);
    configured.add("setAlpnProtocols");
  }

  public byte[] getAlpnSelectedProtocol() {
    String p = getApplicationProtocol();
    return p == null || p.isEmpty() ? null : p.getBytes(StandardCharsets.ISO_8859_1);
  }

  public void setUseSessionTickets(boolean on) { configured.add("setUseSessionTickets"); }

  public void setHostname(String name) { configured.add("setHostname"); }

  @Override
  public InputStream getInputStream() throws IOException {
    startHandshake();
    if (real != null) return real.getInputStream();
    return raw.getInputStream();
  }

  @Override
  public OutputStream getOutputStream() throws IOException {
    startHandshake();
    if (real != null) return real.getOutputStream();
    return raw.getOutputStream();
  }

  @Override
  public SSLSession getSession() {
    if (session == null) {
      try {
        startHandshake();
      } catch (IOException e) {
        return new Session(new X509Certificate[0]);
      }
    }
    return session;
  }

  @Override
  public SSLSession getHandshakeSession() {
    return null;
  }

  @Override
  public String getApplicationProtocol() {
    // Null until the handshake is over, as SSLSocket says: gRPC's Android negotiator asks before it, and takes "" for an answer.
    if (session == null) return null;
    SSLSocket r = real;
    if (r == null) return alpn;
    String p = r.getApplicationProtocol();
    return p == null ? "" : p;
  }

  @Override
  public String getHandshakeApplicationProtocol() {
    return "";
  }

  @Override public String[] getSupportedCipherSuites() { return supported(); }
  @Override public String[] getEnabledCipherSuites() { return suites.clone(); }
  @Override public void setEnabledCipherSuites(String[] s) { suites = s.clone(); suitesSet = true; }
  @Override public String[] getSupportedProtocols() { return PROTOCOLS.clone(); }
  @Override public String[] getEnabledProtocols() { return protocols.clone(); }
  @Override public void setEnabledProtocols(String[] p) { protocols = p.clone(); protocolsSet = true; }
  @Override public void addHandshakeCompletedListener(HandshakeCompletedListener l) { listeners.add(l); }
  @Override public void removeHandshakeCompletedListener(HandshakeCompletedListener l) { listeners.remove(l); }
  @Override public void setUseClientMode(boolean m) { clientMode = m; }
  @Override public boolean getUseClientMode() { return clientMode; }
  @Override public void setNeedClientAuth(boolean n) { need = n; }
  @Override public boolean getNeedClientAuth() { return need; }
  @Override public void setWantClientAuth(boolean w) { want = w; }
  @Override public boolean getWantClientAuth() { return want; }
  @Override public void setEnableSessionCreation(boolean f) { create = f; }
  @Override public boolean getEnableSessionCreation() { return create; }

  // The connection itself is the raw socket's.
  @Override public void connect(SocketAddress a, int t) throws IOException { throw new SocketException("already connected"); }
  @Override public void bind(SocketAddress a) throws IOException { throw new SocketException("already bound"); }
  @Override public InetAddress getInetAddress() { return raw.getInetAddress(); }
  @Override public InetAddress getLocalAddress() { return raw.getLocalAddress(); }
  @Override public int getPort() { return raw.getPort(); }
  @Override public int getLocalPort() { return raw.getLocalPort(); }
  @Override public SocketAddress getRemoteSocketAddress() { return raw.getRemoteSocketAddress(); }
  @Override public SocketAddress getLocalSocketAddress() { return raw.getLocalSocketAddress(); }
  @Override public void setTcpNoDelay(boolean on) throws SocketException { raw.setTcpNoDelay(on); }
  @Override public boolean getTcpNoDelay() throws SocketException { return raw.getTcpNoDelay(); }
  @Override public void setSoLinger(boolean on, int l) throws SocketException { raw.setSoLinger(on, l); }
  @Override public int getSoLinger() throws SocketException { return raw.getSoLinger(); }
  @Override public void setSoTimeout(int t) throws SocketException { raw.setSoTimeout(t); }
  @Override public int getSoTimeout() throws SocketException { return raw.getSoTimeout(); }
  @Override public void setSendBufferSize(int s) throws SocketException { raw.setSendBufferSize(s); }
  @Override public int getSendBufferSize() throws SocketException { return raw.getSendBufferSize(); }
  @Override public void setReceiveBufferSize(int s) throws SocketException { raw.setReceiveBufferSize(s); }
  @Override public int getReceiveBufferSize() throws SocketException { return raw.getReceiveBufferSize(); }
  @Override public void setKeepAlive(boolean on) throws SocketException { raw.setKeepAlive(on); }
  @Override public boolean getKeepAlive() throws SocketException { return raw.getKeepAlive(); }
  @Override public void shutdownInput() throws IOException { throw new UnsupportedOperationException("shutdownInput on an SSLSocket"); }
  @Override public void shutdownOutput() throws IOException { throw new UnsupportedOperationException("shutdownOutput on an SSLSocket"); }
  @Override public boolean isConnected() { return raw.isConnected(); }
  @Override public boolean isBound() { return raw.isBound(); }
  @Override public boolean isClosed() { return closed || raw.isClosed(); }
  @Override public boolean isInputShutdown() { return raw.isInputShutdown(); }
  @Override public boolean isOutputShutdown() { return raw.isOutputShutdown(); }

  @Override
  public void close() throws IOException {
    closed = true;
    SSLSocket r = real;
    if (r != null) r.close();
    else if (autoClose) raw.close();
  }

  @Override
  public String toString() {
    return "FakeTlsSocket[" + host + ":" + port + " over " + raw + "]";
  }

  /** The socket factory the JDK's HttpsURLConnection gets while recording or replaying (Net.openConnection). */
  static final SSLSocketFactory FACTORY = new Factory(null);

  /**
   * FakeTlsSocket for the JDK's HttpsURLConnection; with the app's own factory (it set one on the connection,
   * Net.setSSLSocketFactory), that factory does the real handshake with the server, as for app sockets.
   */
  static final class Factory extends SSLSocketFactory {
    final SSLSocketFactory app;

    Factory(SSLSocketFactory app) {
      this.app = app;
    }

    @Override public String[] getDefaultCipherSuites() { return supported(); }
    @Override public String[] getSupportedCipherSuites() { return supported(); }

    @Override
    public java.net.Socket createSocket(java.net.Socket s, String host, int port, boolean autoClose) {
      return new FakeTlsSocket(s, host, port, autoClose, app);
    }

    @Override
    public java.net.Socket createSocket(String host, int port) throws IOException {
      java.net.Socket s = new java.net.Socket();
      Net.connect(s, new java.net.InetSocketAddress(host, port), 0);
      return new FakeTlsSocket(s, host, port, true, app);
    }

    @Override
    public java.net.Socket createSocket(String host, int port, InetAddress local, int localPort) throws IOException {
      return createSocket(host, port);
    }

    @Override
    public java.net.Socket createSocket(InetAddress a, int port) throws IOException {
      return createSocket(a.getHostName(), port);
    }

    @Override
    public java.net.Socket createSocket(InetAddress a, int port, InetAddress local, int localPort) throws IOException {
      return createSocket(a.getHostName(), port);
    }
  }

  private final class Session implements SSLSession {
    private final X509Certificate[] chain;
    private final String protocol, suite;
    private final long created = System.currentTimeMillis();
    private final Map<String, Object> values = new HashMap<>();

    Session(X509Certificate[] chain) {
      this(chain, "TLSv1.3", "TLS_AES_128_GCM_SHA256");
    }

    Session(X509Certificate[] chain, String protocol, String suite) {
      this.chain = chain;
      this.protocol = protocol;
      this.suite = suite;
    }

    @Override public byte[] getId() { return new byte[32]; }
    @Override public SSLSessionContext getSessionContext() { return null; }
    @Override public long getCreationTime() { return created; }
    @Override public long getLastAccessedTime() { return created; }
    @Override public void invalidate() {}
    @Override public boolean isValid() { return true; }
    @Override public void putValue(String n, Object v) { values.put(n, v); }
    @Override public Object getValue(String n) { return values.get(n); }
    @Override public void removeValue(String n) { values.remove(n); }
    @Override public String[] getValueNames() { return values.keySet().toArray(new String[0]); }

    @Override
    public Certificate[] getPeerCertificates() throws SSLPeerUnverifiedException {
      if (chain.length == 0) throw new SSLPeerUnverifiedException("peer not authenticated");
      return chain.clone();
    }

    @Override public Certificate[] getLocalCertificates() { return null; }

    @Override
    public Principal getPeerPrincipal() throws SSLPeerUnverifiedException {
      if (chain.length == 0) throw new SSLPeerUnverifiedException("peer not authenticated");
      return chain[0].getSubjectX500Principal();
    }

    @Override public Principal getLocalPrincipal() { return null; }
    @Override public String getCipherSuite() { return suite; }
    @Override public String getProtocol() { return protocol; }
    @Override public String getPeerHost() { return host; }
    @Override public int getPeerPort() { return port; }
    @Override public int getPacketBufferSize() { return 16709; }
    @Override public int getApplicationBufferSize() { return 16384; }
  }
}
