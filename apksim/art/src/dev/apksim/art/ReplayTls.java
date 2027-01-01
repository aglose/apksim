package dev.apksim.art;

import java.io.*;
import java.net.*;
import java.security.Principal;
import java.security.cert.Certificate;
import java.security.cert.X509Certificate;
import java.util.*;
import javax.net.ssl.*;

/** The recorded peer of a socket-backed HTTP/1 client. Only ever layered over an in-memory
 * ReplayWire. An unconnected JDK socket supplies the configurable protocol and suite lists. */
final class ReplayTls extends SSLSocket {
  private final GuestSocket raw;
  private final SSLSocket config;
  private final boolean autoClose;
  private final Vm vm;
  private final String host;
  private final int port;
  private final List<HandshakeCompletedListener> listeners = new ArrayList<>();
  private SSLSession session;

  ReplayTls(Vm vm, GuestSocket raw, String host, int port, boolean autoClose) throws IOException {
    this(vm, raw, host, port, autoClose, null);
  }

  ReplayTls(Vm vm, GuestSocket raw, String host, int port, boolean autoClose, SSLSocketFactory factory) throws IOException {
    this.vm = vm;
    this.raw = raw;
    this.host = host;
    this.port = port;
    this.autoClose = autoClose;
    raw.wire.secure(factory);
    config = (SSLSocket) SSLSocketFactory.getDefault().createSocket();
  }

  @Override public synchronized void startHandshake() throws IOException {
    if (session != null) return;
    if (raw.isClosed() || !Connectivity.online(vm)) throw new SocketException("network unavailable");
    if (getEnabledCipherSuites().length == 0 || getEnabledProtocols().length == 0)
      throw new SSLHandshakeException("no enabled TLS suite or protocol");
    Certificate[] chain;
    if (raw.wire.liveRules || vm.replay == null) {
      chain = new Certificate[]{new Placeholder(host)};
    } else {
      try { chain = vm.replay.certificates(host); }
      catch (SSLPeerUnverifiedException missing) { chain = new Certificate[]{new Placeholder(host)}; }
    }
    session = new Recorded(chain, getEnabledCipherSuites()[0], getEnabledProtocols()[0]);
    HandshakeCompletedEvent event = new HandshakeCompletedEvent(this, session);
    for (HandshakeCompletedListener l : List.copyOf(listeners)) l.handshakeCompleted(event);
  }
  @Override public SSLSession getSession() {
    try { startHandshake(); return session; }
    catch (IOException e) { throw new IllegalStateException("no recorded TLS session", e); }
  }
  @Override public void addHandshakeCompletedListener(HandshakeCompletedListener l) { listeners.add(Objects.requireNonNull(l)); }
  @Override public void removeHandshakeCompletedListener(HandshakeCompletedListener l) {
    if (!listeners.remove(l)) throw new IllegalArgumentException("no such listener");
  }
  @Override public String[] getEnabledCipherSuites() { return config.getEnabledCipherSuites(); }
  @Override public void setEnabledCipherSuites(String[] names) { config.setEnabledCipherSuites(names); }
  @Override public String[] getSupportedCipherSuites() { return config.getSupportedCipherSuites(); }
  @Override public String[] getEnabledProtocols() { return config.getEnabledProtocols(); }
  @Override public void setEnabledProtocols(String[] protocols) { config.setEnabledProtocols(protocols); }
  @Override public String[] getSupportedProtocols() { return config.getSupportedProtocols(); }
  @Override public void setUseClientMode(boolean client) { config.setUseClientMode(client); }
  @Override public boolean getUseClientMode() { return config.getUseClientMode(); }
  @Override public void setNeedClientAuth(boolean need) { config.setNeedClientAuth(need); }
  @Override public boolean getNeedClientAuth() { return config.getNeedClientAuth(); }
  @Override public void setWantClientAuth(boolean want) { config.setWantClientAuth(want); }
  @Override public boolean getWantClientAuth() { return config.getWantClientAuth(); }
  @Override public void setEnableSessionCreation(boolean enabled) { config.setEnableSessionCreation(enabled); }
  @Override public boolean getEnableSessionCreation() { return config.getEnableSessionCreation(); }
  @Override public SSLParameters getSSLParameters() { return config.getSSLParameters(); }
  @Override public void setSSLParameters(SSLParameters p) { config.setSSLParameters(p); }
  @Override public String getApplicationProtocol() { return session == null ? null : ""; }
  @Override public InputStream getInputStream() throws IOException { startHandshake(); return raw.getInputStream(); }
  @Override public OutputStream getOutputStream() throws IOException { startHandshake(); return raw.getOutputStream(); }
  @Override public void connect(SocketAddress to, int timeout) throws IOException { throw new SocketException("already connected"); }
  @Override public void connect(SocketAddress to) throws IOException { connect(to, 0); }
  @Override public void setSoTimeout(int ms) throws SocketException { raw.setSoTimeout(ms); } // its wire reads it
  @Override public int getSoTimeout() throws SocketException { return raw.getSoTimeout(); }
  @Override public boolean isConnected() { return raw.isConnected(); }
  @Override public boolean isClosed() { return config.isClosed() || raw.isClosed(); }
  @Override public InetAddress getInetAddress() { return raw.getInetAddress(); }
  @Override public int getPort() { return port; }
  @Override public SocketAddress getRemoteSocketAddress() { return raw.getRemoteSocketAddress(); }
  @Override public void close() throws IOException {
    try { config.close(); } finally { if (autoClose) raw.close(); }
  }

  private final class Recorded implements SSLSession {
    private final Certificate[] chain;
    private final String suite, protocol;
    private final long at = System.currentTimeMillis();
    private final Map<String,Object> values = new HashMap<>();
    private boolean valid = true;
    Recorded(Certificate[] chain, String suite, String protocol) {
      this.chain = chain;
      this.suite = suite;
      this.protocol = protocol;
    }
    public String getCipherSuite() { return suite; }
    public String getProtocol() { return protocol; }
    public String getPeerHost() { return host; }
    public int getPeerPort() { return port; }
    public Certificate[] getPeerCertificates() throws SSLPeerUnverifiedException {
      if (chain == null || chain.length == 0) throw new SSLPeerUnverifiedException("peer not authenticated");
      return chain.clone();
    }
    public Certificate[] getLocalCertificates() { return null; }
    public Principal getPeerPrincipal() throws SSLPeerUnverifiedException {
      if (chain == null || chain.length == 0) throw new SSLPeerUnverifiedException("peer not authenticated");
      return ((X509Certificate) chain[0]).getSubjectX500Principal();
    }
    public Principal getLocalPrincipal() { return null; }
    public byte[] getId() { return new byte[0]; }
    public SSLSessionContext getSessionContext() { return null; }
    public long getCreationTime() { return at; }
    public long getLastAccessedTime() { return at; }
    public void invalidate() { valid = false; }
    public boolean isValid() { return valid && !isClosed(); }
    public int getPacketBufferSize() { return 18432; }
    public int getApplicationBufferSize() { return 16384; }
    public Object getValue(String key) { return values.get(key); }
    public String[] getValueNames() { return values.keySet().toArray(String[]::new); }
    public void putValue(String key, Object value) { values.put(key, value); }
    public void removeValue(String key) { values.remove(key); }
  }

  /** Placeholder certificate naming host so hostname verification passes for hand-written HARs and mock rules. */
  private static final class Placeholder extends X509Certificate {
    private static java.security.PublicKey sharedKey;
    private final String host;
    private final javax.security.auth.x500.X500Principal subject;

    Placeholder(String host) {
      this.host = host;
      this.subject = new javax.security.auth.x500.X500Principal("CN=" + host.replace(",", "") + ", O=apksim network replay");
    }

    private static synchronized java.security.PublicKey key() {
      if (sharedKey == null) {
        try {
          java.security.KeyPairGenerator g = java.security.KeyPairGenerator.getInstance("EC");
          g.initialize(256);
          sharedKey = g.generateKeyPair().getPublic();
        } catch (Exception e) { throw new IllegalStateException(e); }
      }
      return sharedKey;
    }

    @Override public Collection<List<?>> getSubjectAlternativeNames() {
      boolean ip = host.matches("[0-9.]+") || host.contains(":");
      return List.of(List.of(ip ? 7 : 2, host));
    }
    @Override public void checkValidity() {}
    @Override public void checkValidity(Date date) {}
    @Override public int getVersion() { return 3; }
    @Override public java.math.BigInteger getSerialNumber() { return java.math.BigInteger.ONE; }
    @Override public Principal getIssuerDN() { return subject; }
    @Override public javax.security.auth.x500.X500Principal getIssuerX500Principal() { return subject; }
    @Override public Principal getSubjectDN() { return subject; }
    @Override public javax.security.auth.x500.X500Principal getSubjectX500Principal() { return subject; }
    @Override public Date getNotBefore() { return new Date(0); }
    @Override public Date getNotAfter() { return new Date(4102444800000L); }
    @Override public byte[] getTBSCertificate() throws java.security.cert.CertificateEncodingException { throw new java.security.cert.CertificateEncodingException("placeholder"); }
    @Override public byte[] getSignature() { return new byte[0]; }
    @Override public String getSigAlgName() { return "NONE"; }
    @Override public String getSigAlgOID() { return "0.0"; }
    @Override public byte[] getSigAlgParams() { return null; }
    @Override public boolean[] getIssuerUniqueID() { return null; }
    @Override public boolean[] getSubjectUniqueID() { return null; }
    @Override public boolean[] getKeyUsage() { return null; }
    @Override public int getBasicConstraints() { return -1; }
    @Override public Set<String> getCriticalExtensionOIDs() { return null; }
    @Override public Set<String> getNonCriticalExtensionOIDs() { return null; }
    @Override public byte[] getExtensionValue(String oid) { return null; }
    @Override public boolean hasUnsupportedCriticalExtension() { return false; }
    @Override public byte[] getEncoded() { return ("apksim placeholder certificate for " + host).getBytes(java.nio.charset.StandardCharsets.UTF_8); }
    @Override public void verify(java.security.PublicKey k) {}
    @Override public void verify(java.security.PublicKey k, String provider) {}
    @Override public java.security.PublicKey getPublicKey() { return key(); }
    @Override public String toString() { return "Placeholder[" + subject + "]"; }
  }
}
