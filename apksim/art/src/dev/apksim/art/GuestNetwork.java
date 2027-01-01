package dev.apksim.art;

import dev.apksim.net.HarFile;
import dev.apksim.net.HarFile.Header;
import dev.apksim.net.TlsTrust;
import java.io.*;
import java.lang.ref.WeakReference;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.*;
import java.security.cert.Certificate;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.zip.GZIPInputStream;
import javax.net.ssl.*;

/**
 * Per-VM guest network engine: --network-host routing, --network-trust TLS roots, HAR recording,
 * HTTP/1.1 socket tap, network failure tracking, and per-VM network inspector.
 */
final class GuestNetwork {
  record Route(String host, int port, byte[] syntheticIp) {}

  private final Vm vm;
  final GuestInspector inspector = new GuestInspector();

  // ---- host mapping & synthetic placeholder IPs (198.18.0.0/15) ----
  private final Map<String, Route> routes = new ConcurrentHashMap<>();
  private final Map<String, byte[]> placeholders = new ConcurrentHashMap<>();
  private final Map<String, String> byIp = new ConcurrentHashMap<>();
  private int nextIp = 1;

  // ---- TLS trust (--network-trust) ----
  private volatile List<X509Certificate> trustedCerts = List.of();
  private volatile KeyStore mergedTrustStore;
  private volatile X509TrustManager mergedTrustManager;
  private volatile X509TrustManager extraTrustManager;
  private SSLContext defaultSslContext;
  private SSLSocketFactory defaultSslSocketFactory, defaultHttpsFactory;
  private final Set<String> missingAuthorities = ConcurrentHashMap.newKeySet();
  /** This thread fetches what a replay lacks, which counts the request itself when it fails. */
  final ThreadLocal<Boolean> fetching = ThreadLocal.withInitial(() -> false);
  /** A handshake of this thread's was refused and counted: the entry of its request is not another failure. */
  final ThreadLocal<Boolean> refused = ThreadLocal.withInitial(() -> false);
  private final Set<String> loggedTrust = ConcurrentHashMap.newKeySet();

  // ---- recording (--network record FILE) ----
  private volatile Path recordFile;
  private volatile HarFile.MatchConfig matchConfig = HarFile.MatchConfig.DEFAULT;
  private final List<HarFile.Entry> recorded = new ArrayList<>();
  private final Map<String, List<byte[]>> recordedCerts = new LinkedHashMap<>();
  private final Object recordLock = new Object();
  private final AtomicBoolean flushScheduled = new AtomicBoolean();
  private volatile boolean dirty, writtenOnce;

  // ---- network failures (`network failures [clear]`) ----
  private long failureCount;
  private final ArrayDeque<String> recentFailures = new ArrayDeque<>();
  private static final int MAX_FAILURES_KEPT = 5;

  // ---- passive socket tap registry ----
  private final Map<Socket, TapSession> taps = Collections.synchronizedMap(new WeakHashMap<>());

  GuestNetwork(Vm vm) { this.vm = vm; }

  // ---- configuration ----

  void setMatchConfig(HarFile.MatchConfig config) {
    if (config != null) matchConfig = config;
  }

  HarFile.MatchConfig matchConfig() { return matchConfig; }
  Set<String> redact() { return matchConfig.redact(); }

  synchronized void map(String spec) {
    if (spec == null || spec.isBlank()) throw new IllegalArgumentException("--network-host expects NAME=HOST[:PORT]");
    for (String part : spec.split(",")) {
      String text = part.trim();
      if (text.isEmpty()) continue;
      int eq = text.indexOf('=');
      if (eq <= 0) throw new IllegalArgumentException("--network-host expects NAME=HOST[:PORT]");
      String from = normalizeHost(text.substring(0, eq));
      String to = text.substring(eq + 1);
      int colon = to.lastIndexOf(':');
      boolean hasPort = to.startsWith("[") ? colon > to.indexOf(']') : colon > 0 && to.indexOf(':') == colon;
      String targetHost = hasPort ? to.substring(0, colon) : to;
      if (targetHost.startsWith("[") && targetHost.endsWith("]"))
        targetHost = targetHost.substring(1, targetHost.length() - 1);
      int targetPort = 0;
      if (hasPort) {
        try { targetPort = Integer.parseInt(to.substring(colon + 1)); }
        catch (NumberFormatException e) { throw new IllegalArgumentException("bad --network-host port: " + text); }
        if (targetPort < 1 || targetPort > 65535) throw new IllegalArgumentException("bad --network-host port: " + text);
      }
      if (targetHost.isEmpty()) throw new IllegalArgumentException("bad --network-host: " + text);
      byte[] ip = allocateIp(from);
      routes.put(from, new Route(targetHost, targetPort, ip));
      vm.webTransport.map(text);
    }
  }

  private synchronized byte[] allocateIp(String hostLower) {
    byte[] existing = placeholders.get(hostLower);
    if (existing != null) return existing;
    int seq = nextIp++;
    int b1 = 18 + ((seq >>> 16) & 1);
    int b2 = (seq >>> 8) & 0xff;
    int b3 = seq & 0xff;
    if (b3 == 0 || b3 == 255) { seq = nextIp++; b1 = 18 + ((seq >>> 16) & 1); b2 = (seq >>> 8) & 0xff; b3 = seq & 0xff; }
    byte[] ip = new byte[]{(byte) 198, (byte) b1, (byte) b2, (byte) b3};
    placeholders.put(hostLower, ip);
    byIp.put((ip[0] & 0xff) + "." + (ip[1] & 0xff) + "." + (ip[2] & 0xff) + "." + (ip[3] & 0xff), hostLower);
    return ip;
  }

  static String normalizeHost(String name) {
    if (name == null) return "";
    String s = name.trim();
    if (s.startsWith("[") && s.endsWith("]")) s = s.substring(1, s.length() - 1);
    return s.toLowerCase(Locale.ROOT);
  }

  boolean hasHostMaps() { return !routes.isEmpty(); }

  Route routeForHost(String host) {
    return host == null ? null : routes.get(normalizeHost(host));
  }

  String hostForAddress(InetAddress address) {
    if (address == null) return null;
    return byIp.get(address.getHostAddress());
  }

  String hostForIpBytes(byte[] ip) {
    if (ip == null || ip.length != 4) return null;
    return byIp.get((ip[0] & 0xff) + "." + (ip[1] & 0xff) + "." + (ip[2] & 0xff) + "." + (ip[3] & 0xff));
  }

  Route routeForAddress(InetAddress address) {
    String host = hostForAddress(address);
    return host == null ? null : routes.get(host);
  }

  InetAddress[] resolveMapped(String host) throws UnknownHostException {
    Route r = routeForHost(host);
    if (r == null) return null;
    return new InetAddress[]{InetAddress.getByAddress(host, r.syntheticIp)};
  }

  InetAddress placeholderAddress(String host) throws UnknownHostException {
    byte[] ip = allocateIp(normalizeHost(host));
    return InetAddress.getByAddress(host, ip);
  }

  // ---- TLS trust (--network-trust) ----

  void trust(String spec) throws IOException, GeneralSecurityException {
    byte[] pem = spec.startsWith("inline:")
        ? Base64.getDecoder().decode(spec.substring(7))
        : Files.readAllBytes(Standby.path(spec));
    List<X509Certificate> certs = new ArrayList<>();
    try (InputStream in = new ByteArrayInputStream(pem)) {
      for (var cert : CertificateFactory.getInstance("X.509").generateCertificates(in)) {
        if (cert instanceof X509Certificate x) certs.add(x);
      }
    }
    if (certs.isEmpty()) throw new IOException("empty --network-trust file");
    KeyStore extra = KeyStore.getInstance(KeyStore.getDefaultType());
    extra.load(null, null);
    for (int i = 0; i < certs.size(); i++) extra.setCertificateEntry("trust-" + i, certs.get(i));
    TrustManagerFactory extraTmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    extraTmf.init(extra);
    X509TrustManager extraTm = firstX509(extraTmf.getTrustManagers());

    KeyStore merged = KeyStore.getInstance(KeyStore.getDefaultType());
    merged.load(null, null);
    TrustManagerFactory sysTmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    sysTmf.init((KeyStore) null);
    X509TrustManager sysTm = firstX509(sysTmf.getTrustManagers());
    int n = 0;
    if (sysTm != null) {
      for (X509Certificate c : sysTm.getAcceptedIssuers()) merged.setCertificateEntry("sys-" + (n++), c);
    }
    for (X509Certificate c : certs) merged.setCertificateEntry("extra-" + (n++), c);
    TrustManagerFactory mergedTmf = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    mergedTmf.init(merged);
    X509TrustManager mergedTm = firstX509(mergedTmf.getTrustManagers());

    trustedCerts = List.copyOf(certs);
    mergedTrustStore = merged;
    mergedTrustManager = mergedTm;
    extraTrustManager = extraTm;
    synchronized (this) {
      defaultSslContext = TlsTrust.defaultContext(mergedTm, this::handshakeRefused);
      defaultSslSocketFactory = defaultHttpsFactory = null;
    }

    vm.webTransport.trust(mergedTm, this::handshakeRefused);
    vm.storage.refreshCacerts();
  }

  private static X509TrustManager firstX509(TrustManager[] tms) {
    for (TrustManager tm : tms) if (tm instanceof X509TrustManager x) return x;
    return null;
  }

  boolean hasTrust() { return !trustedCerts.isEmpty(); }
  List<X509Certificate> trustedCerts() { return trustedCerts; }
  KeyStore mergedTrustStore() { return mergedTrustStore; }

  /** The JVM's default TLS, but that a handshake refused for an unknown authority is told; or the app's own, once it has set one. */
  synchronized SSLContext defaultSslContext() throws NoSuchAlgorithmException {
    if (defaultSslContext == null) {
      if (System.getProperty("javax.net.ssl.keyStore") != null) return SSLContext.getDefault(); // the JVM has a client certificate for it
      try { defaultSslContext = TlsTrust.defaultContext(TlsTrust.ofJvm(), this::handshakeRefused); }
      catch (GeneralSecurityException e) { return SSLContext.getDefault(); }
    }
    return defaultSslContext;
  }

  /** The same one each time: the JDK uses a kept-alive connection again only for the same factory. */
  synchronized SSLSocketFactory defaultSslSocketFactory() {
    try {
      if (defaultSslSocketFactory == null) defaultSslSocketFactory = defaultSslContext().getSocketFactory();
      return defaultSslSocketFactory;
    } catch (NoSuchAlgorithmException e) {
      return (SSLSocketFactory) SSLSocketFactory.getDefault();
    }
  }

  synchronized void setDefaultSslContext(SSLContext c) {
    SSLContext.setDefault(c);
    defaultSslContext = c;
    defaultSslSocketFactory = null;
  }

  /** What an HTTPS connection has when it is opened: what the app set, or the default there was when one was first asked for, as the JDK has it. */
  synchronized SSLSocketFactory defaultHttpsFactory() {
    if (defaultHttpsFactory == null) defaultHttpsFactory = defaultSslSocketFactory();
    return defaultHttpsFactory;
  }

  synchronized void setDefaultHttpsFactory(SSLSocketFactory f) {
    HttpsURLConnection.setDefaultSSLSocketFactory(f);
    defaultHttpsFactory = f;
  }

  /** `SSLContext.init` in app code. */
  void initTls(SSLContext c, KeyManager[] keys, TrustManager[] trust, SecureRandom random) throws KeyManagementException {
    TlsTrust.init(c, keys, wrapTrustManagers(trust), random, new TlsTrust.Owner() {
      @Override public X509TrustManager platform() throws GeneralSecurityException { return hasTrust() ? mergedTrustManager : TlsTrust.ofJvm(); }
      @Override public void refused(TlsTrust.Refusal r) { handshakeRefused(r); }
    });
  }

  /** Counted each time; the log names an authority once, and only if it can be added from outside. */
  private void handshakeRefused(TlsTrust.Refusal r) {
    if (!fetching.get()) noteFailure(r.line());
    refused.set(true);
    if (!r.platform() || missingAuthorities.size() >= 100 || !missingAuthorities.add(r.issuer())) return;
    System.err.println("[apksim] network: " + (r.peer().isEmpty() ? "" : r.peer() + ": ") + "the app does not trust the authority that signed the server's certificate: "
        + r.issuer() + ". If it is a proxy's or your own, launch with --network-trust FILE, its certificate as PEM or DER");
  }

  private TrustManager[] wrapTrustManagers(TrustManager[] original) {
    if (!hasTrust()) return original;
    if (original == null) return new TrustManager[]{mergedTrustManager};
    TrustManager[] wrapped = original.clone();
    for (int i = 0; i < wrapped.length; i++) {
      if (wrapped[i] instanceof X509TrustManager xtm && !(xtm instanceof TrustFallback)) {
        TrustFallback with = new TrustFallback(xtm);
        wrapped[i] = xtm instanceof X509ExtendedTrustManager ? with : new PlainFallback(with);
      }
    }
    return wrapped;
  }

  /** For a trust manager that is not told the socket: as TlsTrust's Plain it must stay one, so that the JDK's TLS checks the server's name after it. */
  private record PlainFallback(TrustFallback with) implements X509TrustManager {
    @Override public void checkClientTrusted(X509Certificate[] chain, String authType) throws CertificateException { with.checkClientTrusted(chain, authType); }
    @Override public void checkServerTrusted(X509Certificate[] chain, String authType) throws CertificateException { with.checkServerTrusted(chain, authType); }
    @Override public X509Certificate[] getAcceptedIssuers() { return with.getAcceptedIssuers(); }
  }

  private final class TrustFallback extends X509ExtendedTrustManager {
    private final X509TrustManager inner;
    TrustFallback(X509TrustManager inner) { this.inner = inner; }

    @Override public void checkClientTrusted(X509Certificate[] chain, String authType) throws CertificateException {
      inner.checkClientTrusted(chain, authType);
    }
    @Override public void checkClientTrusted(X509Certificate[] chain, String authType, Socket socket) throws CertificateException {
      if (inner instanceof X509ExtendedTrustManager ext) ext.checkClientTrusted(chain, authType, socket);
      else inner.checkClientTrusted(chain, authType);
    }
    @Override public void checkClientTrusted(X509Certificate[] chain, String authType, SSLEngine engine) throws CertificateException {
      if (inner instanceof X509ExtendedTrustManager ext) ext.checkClientTrusted(chain, authType, engine);
      else inner.checkClientTrusted(chain, authType);
    }

    @Override public void checkServerTrusted(X509Certificate[] chain, String authType) throws CertificateException {
      try { inner.checkServerTrusted(chain, authType); }
      catch (CertificateException e) { fallback(chain, authType, null, null, e); }
    }
    @Override public void checkServerTrusted(X509Certificate[] chain, String authType, Socket socket) throws CertificateException {
      try {
        if (inner instanceof X509ExtendedTrustManager ext) ext.checkServerTrusted(chain, authType, socket);
        else inner.checkServerTrusted(chain, authType);
      } catch (CertificateException e) { fallback(chain, authType, socket, null, e); }
    }
    @Override public void checkServerTrusted(X509Certificate[] chain, String authType, SSLEngine engine) throws CertificateException {
      try {
        if (inner instanceof X509ExtendedTrustManager ext) ext.checkServerTrusted(chain, authType, engine);
        else inner.checkServerTrusted(chain, authType);
      } catch (CertificateException e) { fallback(chain, authType, null, engine, e); }
    }

    private void fallback(X509Certificate[] chain, String authType, Socket socket, SSLEngine engine,
                          CertificateException original) throws CertificateException {
      X509TrustManager extra = extraTrustManager;
      if (extra == null || chain == null || chain.length == 0) throw original;
      try {
        if (extra instanceof X509ExtendedTrustManager ext && socket != null) ext.checkServerTrusted(chain, authType, socket);
        else if (extra instanceof X509ExtendedTrustManager ext && engine != null) ext.checkServerTrusted(chain, authType, engine);
        else extra.checkServerTrusted(chain, authType);
      } catch (CertificateException second) {
        // Also allow if the leaf certificate itself matches a configured --network-trust certificate directly.
        // Never trust an arbitrary leaf just because an attacker appended a trusted cert later in the chain.
        boolean directMatch = false;
        X509Certificate leaf = chain[0];
        for (X509Certificate trusted : trustedCerts) {
          if (leaf.equals(trusted)) { directMatch = true; break; }
        }
        if (!directMatch) throw original;
      }
      String subject = chain[0].getSubjectX500Principal().getName();
      if (loggedTrust.add(subject)) {
        System.err.println("[apksim] network-trust: accepted certificate for " + subject);
      }
    }

    @Override public X509Certificate[] getAcceptedIssuers() {
      X509Certificate[] base = inner.getAcceptedIssuers();
      List<X509Certificate> extra = trustedCerts;
      if (extra.isEmpty() || base == null || base.length == 0) return base; // one that does not tell still does not
      List<X509Certificate> all = new ArrayList<>(base.length + extra.size());
      all.addAll(Arrays.asList(base));
      all.addAll(extra);
      return all.toArray(X509Certificate[]::new);
    }
  }

  // ---- recording ----

  void startRecord(Path file, HarFile.MatchConfig config) {
    recordFile = Objects.requireNonNull(file);
    if (config != null) matchConfig = config;
    WeakReference<GuestNetwork> ref = new WeakReference<>(this);
    Runtime.getRuntime().addShutdownHook(new Thread(() -> {
      GuestNetwork n = ref.get();
      if (n != null) n.flush();
    }, "apksim-art-net-save"));
  }

  boolean isRecording() { return recordFile != null; }
  boolean observing() { return recordFile != null || inspector.on || ArtRecorder.netOn; }
  boolean interceptHttp(String host) {
    return vm.replay != null || isRecording() || inspector.on || ArtRecorder.netOn || routeForHost(host) != null || hasTrust();
  }

  void record(HarFile.Entry entry, Certificate[] peerCerts) {
    record(entry, peerCerts, 0, 0, false, null);
  }

  void record(HarFile.Entry entry, Certificate[] peerCerts, int ruleId, long addedMs, boolean forwarded, String patch) {
    record(entry, peerCerts, ruleId, addedMs, forwarded, patch, true);
  }

  void record(HarFile.Entry entry, Certificate[] peerCerts, int ruleId, long addedMs, boolean forwarded, String patch, boolean countFailure) {
    if (entry == null) return;
    if (countFailure && (entry.error != null || entry.status >= 500)) {
      noteFailure(entry.method + " " + entry.url + ": " + (entry.error != null ? entry.error : String.valueOf(entry.status)));
    }
    if (ArtRecorder.netOn && vm.recorder != null) vm.recorder.recordHarEntry(entry);
    if (inspector.on) inspector.exchange(entry, redact(), ruleId, addedMs, forwarded, patch);
    if (recordFile == null) return;
    synchronized (recordLock) {
      recorded.add(entry);
      if (peerCerts != null && peerCerts.length > 0 && entry.url != null) {
        try {
          String host = URI.create(entry.url).getHost();
          if (host != null && !host.isEmpty()) {
            List<byte[]> chain = new ArrayList<>(peerCerts.length);
            for (Certificate c : peerCerts) chain.add(c.getEncoded());
            recordedCerts.put(host.toLowerCase(Locale.ROOT), List.copyOf(chain));
          }
        } catch (Exception ignored) {}
      }
      dirty = true;
    }
    scheduleFlush();
  }

  /** A name without an address: a row of the inspector, as a recording has no exchange to show for it. */
  void recordLookupFailure(String host, Throwable error) {
    noteFailure("DNS " + host + ": " + error);
    HarFile.Entry e = new HarFile.Entry();
    e.wallMs = System.currentTimeMillis();
    e.method = "DNS";
    e.url = host;
    e.respBody = ("DNS lookup failed: " + error.getMessage()).getBytes(java.nio.charset.StandardCharsets.UTF_8);
    inspector.exchange(e, java.util.Set.of(), 0, 0, false, null);
  }

  void recordConnectFailure(String host, int port, Throwable error, long startWall, long ms) {
    if (host == null) return;
    String msg = error.getClass().getName() + (error.getMessage() == null ? "" : ": " + error.getMessage());
    noteFailure(host + ":" + port + " connect failed: " + error);
    if (!observing()) return;
    HarFile.Entry e = new HarFile.Entry();
    e.wallMs = startWall;
    e.started = java.time.Instant.ofEpochMilli(startWall).toString();
    e.method = "CONNECT";
    e.url = host + ":" + port;
    e.error = HarFile.CONNECT_FAILED + msg;
    e.timeMs = ms;
    e.connect = ms;
    record(e, null);
  }

  private void scheduleFlush() {
    if (recordFile == null || !flushScheduled.compareAndSet(false, true)) return;
    Thread t = new Thread(() -> {
      try { Thread.sleep(300); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
      flushScheduled.set(false);
      flush();
    }, "apksim-art-net-flush");
    t.setDaemon(true);
    t.start();
  }

  // Snapshot and publish in the same order. Background flush and an explicit save
  // use the same temporary file. Recording new entries need not wait for disk I/O.
  private final Object writer = new Object();

  void flush() {
    synchronized (writer) {
      if (recordFile != null && (dirty || !writtenOnce)) writeRecording(recordFile, true);
    }
    if (vm.replay != null) vm.replay.flushFetched();
  }

  String saveCommand() {
    if (vm.replay != null && vm.replay.hasFetchFile()) return vm.replay.saveFetchedCommand();
    synchronized (writer) {
      if (recordFile == null) return "error: not recording to a file";
      return writeRecording(recordFile, false);
    }
  }

  private String writeRecording(Path file, boolean background) {
    List<HarFile.Entry> entries;
    Map<String, List<byte[]>> certs;
    synchronized (recordLock) {
      dirty = false;
      entries = new ArrayList<>(recorded);
      certs = new LinkedHashMap<>(recordedCerts);
    }
    try {
      int count = HarFile.write(file, entries, certs, redact(), null, false);
      writtenOnce = true;
      return "saved " + count + " entries to " + file;
    } catch (IOException e) {
      dirty = true;
      if (background) System.err.println("[apksim] network record: cannot write " + file + ": " + e);
      return "error: cannot write " + file + ": " + e;
    }
  }

  String statusSuffix() {
    StringBuilder b = new StringBuilder();
    if (recordFile != null) {
      int count;
      synchronized (recordLock) { count = recorded.size(); }
      b.append("; recording to ").append(recordFile).append(", ").append(count).append(" recorded");
    }
    if (inspector.on) b.append("; inspector on");
    return b.toString();
  }

  // ---- failures (`network failures [clear]`) ----

  synchronized void noteFailure(String what) {
    if (what == null || what.isEmpty()) return;
    String line = what.replace('\n', ' ').replace('\r', ' ');
    if (line.length() > 200) line = line.substring(0, 200) + "...";
    failureCount++;
    recentFailures.addLast(line);
    while (recentFailures.size() > MAX_FAILURES_KEPT) recentFailures.removeFirst();
  }

  synchronized String failuresCommand(boolean clear) {
    StringBuilder b = new StringBuilder().append(failureCount).append(" failed");
    String sep = ": ";
    for (String line : recentFailures) {
      b.append(sep).append(line);
      sep = " | ";
    }
    if (clear) {
      failureCount = 0;
      recentFailures.clear();
    }
    return b.toString();
  }

  // ---- passive HTTP/1.1 socket tap ----

  void registerTap(Socket socket, String host, int port, boolean secure) {
    if (!observing() || socket == null || host == null) return;
    if (isPlainLoopback(host) && routeForHost(host) == null) return;
    taps.put(socket, new TapSession(this, socket, host, port, secure));
  }

  InputStream tapInput(Socket socket, InputStream in) {
    TapSession session = taps.get(socket);
    return session == null ? in : session.wrapInput(in);
  }

  OutputStream tapOutput(Socket socket, OutputStream out) {
    TapSession session = taps.get(socket);
    return session == null ? out : session.wrapOutput(out);
  }

  private static boolean isPlainLoopback(String host) {
    String h = normalizeHost(host);
    return h.equals("localhost") || h.equals("::1") || h.equals("0:0:0:0:0:0:0:1") || h.matches("127(\\.[0-9]{1,3}){3}");
  }

  /** Lightweight passive HTTP/1.1 exchange tap on a direct socket (OkHttp / raw Socket / SSLSocket). */
  private static final class TapSession {
    private static final int MAX_BUF = 8 * 1024 * 1024;
    private final GuestNetwork net;
    private final WeakReference<Socket> socketRef;
    private final String host;
    private final int port;
    private final boolean secure;
    private final SliceBuf reqBuf = new SliceBuf();
    private final SliceBuf respBuf = new SliceBuf();
    private final ArrayDeque<PendingReq> pending = new ArrayDeque<>();
    private boolean broken;

    private record PendingReq(String method, String url, List<Header> headers, byte[] body, long wallMs) {}

    /** Compacting byte buffer that avoids O(n^2) full-buffer copies on streaming chunks. */
    private static final class SliceBuf {
      byte[] data = new byte[4096];
      int head, tail;
      int size() { return tail - head; }
      void clear() { head = tail = 0; }
      boolean append(byte[] b, int off, int len, int limit) {
        if (size() + len > limit) { clear(); return false; }
        if (tail + len > data.length) {
          compact();
          if (tail + len > data.length) {
            int next = Math.max(data.length * 2, tail + len);
            data = Arrays.copyOf(data, Math.min(limit, next));
          }
        }
        System.arraycopy(b, off, data, tail, len);
        tail += len;
        return true;
      }
      void consume(int newHead) {
        head = newHead;
        if (head == tail) head = tail = 0;
        else if (head >= 4096 && head * 2 >= data.length) compact();
      }
      private void compact() {
        if (head > 0) {
          int len = tail - head;
          if (len > 0) System.arraycopy(data, head, data, 0, len);
          head = 0;
          tail = len;
        }
      }
    }

    TapSession(GuestNetwork net, Socket socket, String host, int port, boolean secure) {
      this.net = net;
      this.socketRef = new WeakReference<>(socket);
      this.host = host;
      this.port = port;
      this.secure = secure;
    }

    private void detach() {
      Socket s = socketRef.get();
      if (s != null) net.taps.remove(s, this);
    }

    OutputStream wrapOutput(OutputStream out) {
      return new FilterOutputStream(out) {
        @Override public void write(int b) throws IOException {
          out.write(b);
          onSend(new byte[]{(byte) b}, 0, 1);
        }
        @Override public void write(byte[] b, int off, int len) throws IOException {
          out.write(b, off, len);
          if (len > 0) onSend(b, off, len);
        }
        @Override public void close() throws IOException {
          try { out.close(); } finally { detach(); }
        }
      };
    }

    InputStream wrapInput(InputStream in) {
      return new FilterInputStream(in) {
        @Override public int read() throws IOException {
          int b = in.read();
          if (b >= 0) onRecv(new byte[]{(byte) b}, 0, 1);
          else onEof();
          return b;
        }
        @Override public int read(byte[] b, int off, int len) throws IOException {
          int n = in.read(b, off, len);
          if (n > 0) onRecv(b, off, n);
          else if (n < 0) onEof();
          return n;
        }
        @Override public void close() throws IOException {
          try { in.close(); } finally { onEof(); detach(); }
        }
      };
    }

    private synchronized void onSend(byte[] b, int off, int len) {
      if (broken) return;
      if (!reqBuf.append(b, off, len, MAX_BUF)) { broken = true; return; }
      tryParseRequests();
    }

    private synchronized void onRecv(byte[] b, int off, int len) {
      if (broken) return;
      if (!respBuf.append(b, off, len, MAX_BUF)) { broken = true; return; }
      tryParseResponses(false);
    }

    private synchronized void onEof() {
      if (!broken) tryParseResponses(true);
      detach();
    }

    private void tryParseRequests() {
      byte[] data = reqBuf.data;
      int pos = reqBuf.head, end = reqBuf.tail;
      while (pos < end) {
        int headEnd = indexOfCrlfCrlf(data, pos, end);
        if (headEnd < 0) break;
        String head = new String(data, pos, headEnd - pos, StandardCharsets.ISO_8859_1);
        String[] lines = head.split("\r\n");
        if (lines.length == 0) { broken = true; return; }
        String[] first = lines[0].split(" ", 3);
        if (first.length != 3 || !first[2].startsWith("HTTP/1.")) { broken = true; return; }
        List<Header> hs = new ArrayList<>();
        String hostHeader = null;
        int contentLength = 0;
        boolean chunked = false;
        for (int i = 1; i < lines.length; i++) {
          int colon = lines[i].indexOf(':');
          if (colon <= 0) continue;
          String k = lines[i].substring(0, colon).trim(), v = lines[i].substring(colon + 1).trim();
          hs.add(new Header(k, v));
          if (k.equalsIgnoreCase("Host")) hostHeader = v;
          else if (k.equalsIgnoreCase("Content-Length")) {
            try { contentLength = Integer.parseInt(v); } catch (NumberFormatException ignored) {}
          } else if (k.equalsIgnoreCase("Transfer-Encoding") && v.toLowerCase(Locale.ROOT).contains("chunked")) chunked = true;
        }
        int bodyStart = headEnd + 4;
        byte[] body;
        int nextPos;
        if (chunked) {
          Chunked parsed = parseChunked(data, bodyStart, end);
          if (parsed == null) break;
          body = parsed.body;
          nextPos = parsed.end;
        } else {
          if (end - bodyStart < contentLength) break;
          body = Arrays.copyOfRange(data, bodyStart, bodyStart + contentLength);
          nextPos = bodyStart + contentLength;
        }
        String authority = hostHeader != null && !hostHeader.isEmpty() ? hostHeader
            : host + ((secure && port == 443) || (!secure && port == 80) ? "" : ":" + port);
        String target = first[1];
        String url = target.startsWith("http://") || target.startsWith("https://")
            ? target : (secure ? "https://" : "http://") + authority + (target.startsWith("/") ? target : "/" + target);
        pending.addLast(new PendingReq(first[0], url, List.copyOf(hs), body, System.currentTimeMillis()));
        pos = nextPos;
      }
      if (pos > reqBuf.head) reqBuf.consume(pos);
    }

    private void tryParseResponses(boolean eof) {
      byte[] data = respBuf.data;
      int pos = respBuf.head, end = respBuf.tail;
      while (pos < end && !pending.isEmpty()) {
        int headEnd = indexOfCrlfCrlf(data, pos, end);
        if (headEnd < 0) break;
        String head = new String(data, pos, headEnd - pos, StandardCharsets.ISO_8859_1);
        String[] lines = head.split("\r\n");
        if (lines.length == 0 || !lines[0].startsWith("HTTP/1.")) { broken = true; return; }
        String[] first = lines[0].split(" ", 3);
        if (first.length < 2) { broken = true; return; }
        int status;
        try { status = Integer.parseInt(first[1]); } catch (NumberFormatException e) { broken = true; return; }
        String statusText = first.length > 2 ? first[2] : "";
        if (status >= 100 && status < 200 && status != 101) {
          pos = headEnd + 4;
          continue;
        }
        List<Header> hs = new ArrayList<>();
        int contentLength = -1;
        boolean chunked = false;
        boolean gzip = false;
        for (int i = 1; i < lines.length; i++) {
          int colon = lines[i].indexOf(':');
          if (colon <= 0) continue;
          String k = lines[i].substring(0, colon).trim(), v = lines[i].substring(colon + 1).trim();
          hs.add(new Header(k, v));
          if (k.equalsIgnoreCase("Content-Length")) {
            try { contentLength = Integer.parseInt(v); } catch (NumberFormatException ignored) {}
          } else if (k.equalsIgnoreCase("Transfer-Encoding") && v.toLowerCase(Locale.ROOT).contains("chunked")) chunked = true;
          else if (k.equalsIgnoreCase("Content-Encoding") && v.strip().matches("(?i)(x-)?gzip")) gzip = true;
        }
        PendingReq req = pending.peekFirst();
        boolean noBody = "HEAD".equalsIgnoreCase(req.method) || status == 204 || status == 304;
        int bodyStart = headEnd + 4;
        byte[] rawBody;
        int nextPos;
        if (noBody) {
          rawBody = new byte[0];
          nextPos = bodyStart;
        } else if (chunked) {
          Chunked parsed = parseChunked(data, bodyStart, end);
          if (parsed == null) break;
          rawBody = parsed.body;
          nextPos = parsed.end;
        } else if (contentLength >= 0) {
          if (end - bodyStart < contentLength) break;
          rawBody = Arrays.copyOfRange(data, bodyStart, bodyStart + contentLength);
          nextPos = bodyStart + contentLength;
        } else if (eof) {
          rawBody = Arrays.copyOfRange(data, bodyStart, end);
          nextPos = end;
        } else {
          break;
        }
        pending.pollFirst();
        byte[] decoded = rawBody;
        boolean decodedGzip = false;
        if (gzip && rawBody.length > 0) {
          try (GZIPInputStream gis = new GZIPInputStream(new ByteArrayInputStream(rawBody))) {
            decoded = gis.readAllBytes();
            decodedGzip = true;
          } catch (IOException ignored) {}
        }
        HarFile.Entry e = new HarFile.Entry();
        e.wallMs = req.wallMs;
        e.started = java.time.Instant.ofEpochMilli(req.wallMs).toString();
        e.timeMs = Math.max(0, System.currentTimeMillis() - req.wallMs);
        e.method = req.method;
        e.url = req.url;
        e.reqHeaders = req.headers;
        e.reqBody = req.body;
        e.reqSha = HarFile.hash(req.body);
        e.status = status;
        e.statusText = statusText;
        e.respHeaders = hs;
        e.respBody = decoded;
        e.gzip = decodedGzip;
        Certificate[] certs = null;
        Socket sock = socketRef.get();
        if (sock instanceof SSLSocket ssl) {
          try { certs = ssl.getSession().getPeerCertificates(); } catch (Exception ignored) {}
        }
        net.record(e, certs);
        pos = nextPos;
      }
      if (pos > respBuf.head) respBuf.consume(pos);
    }

    private record Chunked(byte[] body, int end) {}

    private static Chunked parseChunked(byte[] data, int start, int limit) {
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      int pos = start;
      while (true) {
        int lineEnd = indexOfCrlf(data, pos, limit);
        if (lineEnd < 0) return null;
        String lenLine = new String(data, pos, lineEnd - pos, StandardCharsets.ISO_8859_1).split(";", 2)[0].trim();
        int size;
        try { size = Integer.parseInt(lenLine, 16); } catch (NumberFormatException e) { return null; }
        pos = lineEnd + 2;
        if (size == 0) {
          while (true) {
            int tEnd = indexOfCrlf(data, pos, limit);
            if (tEnd < 0) return null;
            if (tEnd == pos) return new Chunked(out.toByteArray(), tEnd + 2);
            pos = tEnd + 2;
          }
        }
        if (limit - pos < size + 2) return null;
        out.write(data, pos, size);
        pos += size + 2;
      }
    }

    private static int indexOfCrlf(byte[] data, int from, int limit) {
      for (int i = from; i + 1 < limit; i++) if (data[i] == '\r' && data[i + 1] == '\n') return i;
      return -1;
    }

    private static int indexOfCrlfCrlf(byte[] data, int from, int limit) {
      for (int i = from; i + 3 < limit; i++)
        if (data[i] == '\r' && data[i + 1] == '\n' && data[i + 2] == '\r' && data[i + 3] == '\n') return i;
      return -1;
    }
  }
}
