package android.net.http;

import android.content.Context;
import android.net.Network;
import java.io.IOException;
import java.net.Proxy;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.net.URLStreamHandlerFactory;
import java.time.Instant;
import java.util.Set;
import java.util.concurrent.Executor;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * The platform's HTTP client, over this engine's HttpURLConnection: HTTP/1.1 with gzip, no cache, no QUIC. A server cannot tell
 * the app which of them it could have had, and an app cannot see it but in the protocol of an answer.
 */
public abstract class HttpEngine {
  public static class Builder {
    public static final int HTTP_CACHE_DISABLED = 0, HTTP_CACHE_DISK = 3, HTTP_CACHE_DISK_NO_HTTP = 2,
        HTTP_CACHE_IN_MEMORY = 1;
    private String agent, storage;

    public Builder(Context context) { agent = agent(context); }
    private static String agent(Context context) { return context.getPackageName() + " " + System.getProperty("http.agent"); }

    public String getDefaultUserAgent() { return agent; }
    public Builder setUserAgent(String to) { agent = to; return this; }
    public Builder setStoragePath(String to) {
      if (!new java.io.File(to).isDirectory()) throw new IllegalArgumentException("Storage path must be set to existing directory");
      storage = to;
      return this;
    }
    public Builder setEnableQuic(boolean to) { return this; }
    public Builder setEnableHttp2(boolean to) { return this; }
    public Builder setEnableBrotli(boolean to) { return this; }
    public Builder setEnableHttpCache(int mode, long size) {
      boolean disk = mode == HTTP_CACHE_DISK || mode == HTTP_CACHE_DISK_NO_HTTP;
      if (mode < HTTP_CACHE_DISABLED || mode > HTTP_CACHE_DISK) throw new IllegalArgumentException("Unknown cache mode");
      if (disk && storage == null) throw new IllegalArgumentException("Storage path must be set");
      return this;
    }
    public Builder addQuicHint(String host, int port, int alternate) {
      if (host.contains("/")) throw new IllegalArgumentException("Illegal QUIC Hint Host: " + host);
      return this;
    }
    public Builder addPublicKeyPins(String host, Set<byte[]> pins, boolean subdomains, Instant until) { throw new UnsupportedOperationException("HttpEngine.Builder.addPublicKeyPins"); }
    public Builder setEnablePublicKeyPinningBypassForLocalTrustAnchors(boolean to) { return this; }
    public Builder setQuicOptions(QuicOptions to) { return this; }
    public Builder setDnsOptions(DnsOptions to) { return this; }
    public Builder setConnectionMigrationOptions(ConnectionMigrationOptions to) { return this; }
    public HttpEngine build() { return new Engine(agent); }
  }

  HttpEngine() {}
  public static String getVersionString() { return "HttpEngine/apksim"; }
  public abstract void shutdown();
  public void bindToNetwork(Network to) {} // the device has one
  public abstract URLConnection openConnection(URL to) throws IOException;
  public abstract URLStreamHandlerFactory createUrlStreamHandlerFactory();
  public abstract BidirectionalStream.Builder newBidirectionalStreamBuilder(String url, Executor executor, BidirectionalStream.Callback callback);
  public abstract UrlRequest.Builder newUrlRequestBuilder(String url, Executor executor, UrlRequest.Callback callback);

  static final class Engine extends HttpEngine {
    final String agent;
    final AtomicInteger running = new AtomicInteger();
    volatile boolean down;
    Engine(String agent) { this.agent = agent; }

    @Override public void shutdown() {
      if (running.get() != 0) throw new IllegalStateException("Cannot shutdown with running requests.");
      down = true;
    }
    @Override public URLConnection openConnection(URL to) throws IOException { return connection(to, null); }
    URLConnection connection(URL to, Proxy proxy) throws IOException {
      String protocol = to.getProtocol();
      if (!protocol.equals("http") && !protocol.equals("https")) throw new UnsupportedOperationException("Unexpected protocol:" + protocol);
      URL plain = new URL(to.toExternalForm());
      URLConnection made = proxy == null ? plain.openConnection() : plain.openConnection(proxy);
      if (agent != null) made.setRequestProperty("User-Agent", agent);
      return made;
    }
    @Override public URLStreamHandlerFactory createUrlStreamHandlerFactory() {
      return protocol -> !protocol.equals("http") && !protocol.equals("https") ? null : new URLStreamHandler() {
        @Override protected URLConnection openConnection(URL to) throws IOException { return connection(to, null); }
        @Override protected URLConnection openConnection(URL to, Proxy proxy) throws IOException { return connection(to, proxy); }
        @Override protected int getDefaultPort() { return protocol.equals("http") ? 80 : 443; }
      };
    }
    @Override public BidirectionalStream.Builder newBidirectionalStreamBuilder(String url, Executor executor, BidirectionalStream.Callback callback) {
      throw new UnsupportedOperationException("HttpEngine.newBidirectionalStreamBuilder");
    }
    @Override public UrlRequest.Builder newUrlRequestBuilder(String url, Executor executor, UrlRequest.Callback callback) { return new HttpRequest.Maker(this, url, executor, callback); }
  }
}
