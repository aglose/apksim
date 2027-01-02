package dev.apksim.art;

import dev.apksim.net.HarFile.Header;
import java.io.*;
import java.net.*;
import java.security.cert.Certificate;
import java.util.*;
import javax.net.ssl.*;

/**
 * An app's HttpURLConnection when nothing listens to its network. The JDK's own sends each request, so sockets, TLS,
 * proxies, kept connections, streamed bodies and timeouts are its. What the JDK does unlike a phone is done here around
 * it: redirects and cookies are {@link GuestRequest}'s. art/jvm.options has it send the headers it calls restricted
 * and disables its internal retry of a buffered POST when the server closes without an answer.
 */
final class JdkHttp {
  private JdkHttp() {}

  static HttpURLConnection open(Vm vm, URL url, Proxy proxy) throws IOException {
    Chain x = new Chain(vm, url, proxy);
    return url.getProtocol().equals("https") ? new Secure(x) : new Plain(x);
  }

  /** The requests of one connection: the app's, and one for each redirect. */
  private static final class Chain {
    final Vm vm;
    final Proxy proxy;
    final GuestRequest request;
    final List<Header> headers = new ArrayList<>(); // the app's
    volatile HttpURLConnection hop;
    private volatile boolean ready, stopped;
    private List<Header> got; // the app's answer, when there is one
    private SSLSession session;
    private long fixed = -1;
    private int chunk = -1;
    private IOException failure; // no request is sent again, as on a phone

    Chain(Vm vm, URL url, Proxy proxy) throws IOException {
      this.vm = vm;
      this.proxy = proxy;
      request = new GuestRequest(vm, url);
      hop = open();
    }

    private HttpURLConnection open() throws IOException {
      URL plain = new URL(request.url.toExternalForm()); // whose handler is the JDK's
      return (HttpURLConnection) (proxy == null ? plain.openConnection() : plain.openConnection(proxy));
    }

    void header(String name, String value, boolean replace) {
      if (!GuestRequest.frames(name)) hop.setRequestProperty(name, value); // refuses what cannot be sent
      if (replace) headers.removeIf(h -> h.name().equalsIgnoreCase(name));
      headers.add(new Header(name, value));
    }

    String header(String name) {
      String value = null;
      for (Header h : headers) if (h.name().equalsIgnoreCase(name)) value = h.value();
      return value;
    }

    /** Everything that is set before a request is made. */
    private HttpURLConnection prepare(HttpURLConnection next, HttpURLConnection c, List<Header> sent) throws IOException {
      next.setInstanceFollowRedirects(false);
      Authenticator auth = GuestHttpCallbacks.authenticator(vm);
      if (auth != null) next.setAuthenticator(auth);
      else if (Authenticator.getDefault() != null) next.setAuthenticator(new Authenticator() {});
      next.setRequestMethod(request.method);
      next.setConnectTimeout(c.getConnectTimeout());
      next.setReadTimeout(c.getReadTimeout());
      next.setUseCaches(c.getUseCaches() && ResponseCache.getDefault() == null);
      next.setDoInput(c.getDoInput());
      next.setAllowUserInteraction(c.getAllowUserInteraction());
      next.setRequestProperty("User-Agent", vm.system.property("http.agent"));
      Set<String> seen = new TreeSet<>(String.CASE_INSENSITIVE_ORDER);
      for (Header h : sent) {
        if (seen.add(h.name())) next.setRequestProperty(h.name(), h.value());
        else next.addRequestProperty(h.name(), h.value());
      }
      if (c instanceof HttpsURLConnection from && next instanceof HttpsURLConnection to) {
        to.setSSLSocketFactory(from.getSSLSocketFactory());
        to.setHostnameVerifier(from.getHostnameVerifier());
      }
      return next;
    }

    private HttpURLConnection ready(HttpURLConnection c) throws IOException {
      if (!ready) {
        // JDK 24 rewrites even an explicitly set Host in writeRequests. Give the entire
        // direct exchange (including cookies and redirects) to the same sender as a recording.
        if (Runtime.version().feature() == 24 && header("Host") != null && direct() && GuestHttpCallbacks.authenticator(vm) == null) {
          HttpURLConnection other = GuestHttp.open(vm, request.url, request);
          if (fixed >= 0) other.setFixedLengthStreamingMode(fixed);
          if (chunk >= 0) other.setChunkedStreamingMode(chunk);
          other.setRequestMethod(c.getRequestMethod());
          other.setConnectTimeout(c.getConnectTimeout());
          other.setReadTimeout(c.getReadTimeout());
          other.setUseCaches(c.getUseCaches());
          other.setDoOutput(c.getDoOutput());
          other.setDoInput(c.getDoInput());
          other.setIfModifiedSince(c.getIfModifiedSince());
          other.setInstanceFollowRedirects(c.getInstanceFollowRedirects());
          for (Header h : headers) other.addRequestProperty(h.name(), h.value());
          if (c instanceof HttpsURLConnection from && other instanceof HttpsURLConnection to) {
            to.setSSLSocketFactory(from.getSSLSocketFactory());
            to.setHostnameVerifier(from.getHostnameVerifier());
          }
          hop = other;
        } else prepare(hop, c, request.first(c, headers, null)).setDoOutput(c.getDoOutput());
        ready = true;
      }
      return hop;
    }

    private boolean direct() {
      if (proxy != null) return proxy == Proxy.NO_PROXY;
      ProxySelector selector = ProxySelector.getDefault();
      URI uri = GuestRequest.uri(request.url);
      return selector == null || (uri != null && selector.select(uri).equals(List.of(Proxy.NO_PROXY)));
    }

    /** The app's connect() or, when OUT, its getOutputStream(). */
    synchronized OutputStream connect(HttpURLConnection c, boolean out) throws IOException {
      if (failure != null) throw failure;
      if (out && got != null) throw new ProtocolException("cannot write request body after response has been read"); // the JDK's would send it again
      if (got != null) return null;
      try {
        if (out) return ready(c).getOutputStream();
        ready(c).connect();
        return null;
      } catch (ProtocolException e) { throw e; } // a request without a body has not failed
      catch (IOException e) { throw failure = e; }
    }

    /** The connection that has the app's answer, every redirect followed. */
    synchronized HttpURLConnection answer(HttpURLConnection c) throws IOException {
      if (failure != null) throw failure;
      try {
        ready(c).setReadTimeout(c.getReadTimeout());
        while (got == null) follow(c);
      } catch (IOException e) { throw failure = e; }
      request.tooMany();
      return hop;
    }

    /** The JDK's connection forgets a disconnect() that comes while it connects. */
    private void stop() throws SocketException {
      if (!stopped) return;
      hop.disconnect();
      throw new SocketException("Socket closed");
    }

    /** Reads an answer: the app's, or a redirect, whose request is then the next. */
    private void follow(HttpURLConnection c) throws IOException {
      stop();
      // Streaming mode also frames an empty upload, and refuses a missing fixed-length body.
      if (hop instanceof GuestHttp.Observed && (fixed >= 0 || chunk >= 0)) hop.getOutputStream();
      hop.connect();
      stop();
      if (hop instanceof GuestHttp.Observed) {
        hop.getResponseCode();
        stop();
        got = List.of(); // the delegate has already followed redirects and delivered cookies
        return;
      }
      // Keep the handshake even when reading the status releases the last reference to the socket.
      if (hop instanceof HttpsURLConnection ssl) session = ssl.getSSLSession().orElse(null);
      int status = hop.getResponseCode();
      stop();
      request.method = hop.getRequestMethod(); // writing a body makes a GET a POST
      List<Header> answer = new ArrayList<>();
      String value;
      for (int i = 1; (value = hop.getHeaderField(i)) != null; i++) {
        String name = hop.getHeaderFieldKey(i);
        if (name != null) answer.add(new Header(name, value)); // a line without a colon has none
      }
      List<Header> sent = c.getInstanceFollowRedirects() ? request.redirect(status, answer) : null;
      if (sent == null) {
        request.answer(answer);
        got = answer;
        return;
      }
      hop.getInputStream().close(); // so the JDK can use the socket again
      session = null;
      hop = prepare(open(), c, sent);
    }

    /** The connection to read header fields from, or null: one that fails has none. */
    HttpURLConnection fields(HttpURLConnection c) {
      try { return answer(c); } catch (IOException e) { return null; }
    }

    Map<String, List<String>> all(HttpURLConnection c) {
      HttpURLConnection from = fields(c);
      if (from instanceof GuestHttp.Observed) return from.getHeaderFields();
      return from == null ? Collections.emptyMap() : GuestRequest.multimap(got, from.getHeaderField(0));
    }

    void disconnect() {
      stopped = ready; // before there is a request, there is nothing to stop
      hop.disconnect();
    }
  }

  private static final class Plain extends HttpURLConnection {
    private final Chain x;
    Plain(Chain x) { super(x.request.url); this.x = x; }
    private HttpURLConnection answer() throws IOException { connected = true; return x.answer(this); }
    private HttpURLConnection fields() { connected = true; return x.fields(this); }
    @Override public URL getURL() { return x.request.url; }
    @Override public void setRequestProperty(String name, String value) {
      if (value == null) return; // as on a phone
      super.setRequestProperty(name, value);
      x.header(name, value, true);
    }
    @Override public void addRequestProperty(String name, String value) {
      if (value == null) return;
      super.addRequestProperty(name, value);
      x.header(name, value, false);
    }
    @Override public String getRequestProperty(String name) { return x.header(name); }
    @Override public void setFixedLengthStreamingMode(int length) { super.setFixedLengthStreamingMode(length); x.hop.setFixedLengthStreamingMode(length); x.fixed = length; }
    @Override public void setFixedLengthStreamingMode(long length) { super.setFixedLengthStreamingMode(length); x.hop.setFixedLengthStreamingMode(length); x.fixed = length; }
    @Override public void setChunkedStreamingMode(int length) { super.setChunkedStreamingMode(length); x.hop.setChunkedStreamingMode(length); x.chunk = chunkLength; }
    @Override public void connect() throws IOException { connected = true; x.connect(this, false); }
    @Override public void disconnect() { x.disconnect(); }
    @Override public boolean usingProxy() { return x.hop.usingProxy(); }
    @Override public OutputStream getOutputStream() throws IOException {
      connected = true;
      OutputStream out = x.connect(this, true);
      method = x.hop.getRequestMethod(); // a GET with a body is a POST
      return out;
    }
    @Override public int getResponseCode() throws IOException { return answer().getResponseCode(); }
    @Override public String getResponseMessage() throws IOException { return answer().getResponseMessage(); }
    @Override public InputStream getInputStream() throws IOException { return answer().getInputStream(); }
    @Override public InputStream getErrorStream() { return x.hop.getErrorStream(); }
    @Override public String getHeaderField(String name) { HttpURLConnection c = fields(); return c == null ? null : c.getHeaderField(name); }
    @Override public String getHeaderFieldKey(int i) { HttpURLConnection c = fields(); return c == null ? null : c.getHeaderFieldKey(i); }
    @Override public String getHeaderField(int i) { HttpURLConnection c = fields(); return c == null ? null : c.getHeaderField(i); }
    @Override public Map<String, List<String>> getHeaderFields() { connected = true; return x.all(this); }
  }

  private static final class Secure extends HttpsURLConnection {
    private final Chain x;
    Secure(Chain x) { super(x.request.url); this.x = x; setSSLSocketFactory(x.vm.net.defaultHttpsFactory()); }
    private HttpURLConnection answer() throws IOException { connected = true; return x.answer(this); }
    private HttpURLConnection fields() { connected = true; return x.fields(this); }
    @Override public URL getURL() { return x.request.url; }
    @Override public void setRequestProperty(String name, String value) {
      if (value == null) return; // as on a phone
      super.setRequestProperty(name, value);
      x.header(name, value, true);
    }
    @Override public void addRequestProperty(String name, String value) {
      if (value == null) return;
      super.addRequestProperty(name, value);
      x.header(name, value, false);
    }
    @Override public String getRequestProperty(String name) { return x.header(name); }
    @Override public void setFixedLengthStreamingMode(int length) { super.setFixedLengthStreamingMode(length); x.hop.setFixedLengthStreamingMode(length); x.fixed = length; }
    @Override public void setFixedLengthStreamingMode(long length) { super.setFixedLengthStreamingMode(length); x.hop.setFixedLengthStreamingMode(length); x.fixed = length; }
    @Override public void setChunkedStreamingMode(int length) { super.setChunkedStreamingMode(length); x.hop.setChunkedStreamingMode(length); x.chunk = chunkLength; }
    @Override public void connect() throws IOException { connected = true; x.connect(this, false); }
    @Override public void disconnect() { x.disconnect(); }
    @Override public boolean usingProxy() { return x.hop.usingProxy(); }
    @Override public OutputStream getOutputStream() throws IOException {
      connected = true;
      OutputStream out = x.connect(this, true);
      method = x.hop.getRequestMethod(); // a GET with a body is a POST
      return out;
    }
    @Override public int getResponseCode() throws IOException { return answer().getResponseCode(); }
    @Override public String getResponseMessage() throws IOException { return answer().getResponseMessage(); }
    @Override public InputStream getInputStream() throws IOException { return answer().getInputStream(); }
    @Override public InputStream getErrorStream() { return x.hop.getErrorStream(); }
    @Override public String getHeaderField(String name) { HttpURLConnection c = fields(); return c == null ? null : c.getHeaderField(name); }
    @Override public String getHeaderFieldKey(int i) { HttpURLConnection c = fields(); return c == null ? null : c.getHeaderFieldKey(i); }
    @Override public String getHeaderField(int i) { HttpURLConnection c = fields(); return c == null ? null : c.getHeaderField(i); }
    @Override public Map<String, List<String>> getHeaderFields() { connected = true; return x.all(this); }
    private HttpsURLConnection hop() { return (HttpsURLConnection) x.hop; }
    @Override public String getCipherSuite() { return x.session != null ? x.session.getCipherSuite() : hop().getCipherSuite(); }
    @Override public Certificate[] getLocalCertificates() { return x.session != null ? x.session.getLocalCertificates() : hop().getLocalCertificates(); }
    @Override public Certificate[] getServerCertificates() throws SSLPeerUnverifiedException { return x.session != null ? x.session.getPeerCertificates() : hop().getServerCertificates(); }
    @Override public Optional<SSLSession> getSSLSession() { return x.session != null ? Optional.of(x.session) : hop().getSSLSession(); }
  }
}
