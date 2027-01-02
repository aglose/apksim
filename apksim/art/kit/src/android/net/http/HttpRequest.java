package android.net.http;

import android.net.Network;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.HttpURLConnection;
import java.net.MalformedURLException;
import java.net.SocketException;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.UnknownHostException;
import java.nio.ByteBuffer;
import java.util.*;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.zip.GZIPInputStream;

/** A request of HttpEngine. Its network calls run on a thread of the engine, one step at a time, and its callbacks on the app's executor. */
final class HttpRequest extends UrlRequest {
  private static final ExecutorService NET = Executors.newCachedThreadPool(r -> {
    Thread t = new Thread(r, "HttpEngineNetwork");
    t.setDaemon(true);
    return t;
  });

  static final class Maker extends Builder {
    private final HttpEngine.Engine engine;
    private final String url;
    private final Executor executor;
    private final Callback callback;
    private final Fields headers = new Fields();
    private String method;
    private boolean uncached, direct;
    private int priority = REQUEST_PRIORITY_MEDIUM;
    private Integer tag, uid;
    private UploadDataProvider upload;
    private Executor uploader;

    Maker(HttpEngine.Engine engine, String url, Executor executor, Callback callback) {
      this.engine = engine;
      this.url = Objects.requireNonNull(url, "URL is required.");
      this.executor = Objects.requireNonNull(executor, "Executor is required.");
      this.callback = Objects.requireNonNull(callback, "Callback is required.");
    }
    @Override public Builder setHttpMethod(String to) { method = Objects.requireNonNull(to, "Method is required."); return this; }
    @Override public Builder addHeader(String name, String value) {
      headers.add(Objects.requireNonNull(name, "Invalid header name."), Objects.requireNonNull(value, "Invalid header value."));
      return this;
    }
    @Override public Builder setCacheDisabled(boolean to) { uncached = to; return this; }
    @Override public Builder setPriority(int to) { priority = to; return this; }
    @Override public Builder setDirectExecutorAllowed(boolean to) { direct = to; return this; }
    @Override public Builder bindToNetwork(Network to) { return this; } // the device has one
    @Override public Builder setTrafficStatsTag(int to) { tag = to; return this; }
    @Override public Builder setTrafficStatsUid(int to) { uid = to; return this; }
    @Override public Builder setUploadDataProvider(UploadDataProvider from, Executor on) {
      upload = Objects.requireNonNull(from, "Invalid UploadDataProvider.");
      uploader = Objects.requireNonNull(on, "Invalid UploadDataProvider Executor.");
      if (method == null) method = "POST";
      return this;
    }
    @Override public UrlRequest build() { return new HttpRequest(this); }
  }

  static final class Fields extends HeaderBlock {
    private final List<Map.Entry<String, String>> all = new ArrayList<>();
    void add(String name, String value) { all.add(new AbstractMap.SimpleImmutableEntry<>(name, value)); }
    String get(String name) {
      for (Map.Entry<String, String> e : all) if (e.getKey().equalsIgnoreCase(name)) return e.getValue();
      return null;
    }
    @Override public List<Map.Entry<String, String>> getAsList() { return Collections.unmodifiableList(all); }
    @Override public Map<String, List<String>> getAsMap() {
      Map<String, List<String>> out = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
      for (Map.Entry<String, String> e : all) out.computeIfAbsent(e.getKey(), k -> new ArrayList<>()).add(e.getValue());
      return Collections.unmodifiableMap(out);
    }
    @Override public String toString() { return all.toString(); }
  }

  private static final class Info extends UrlResponseInfo {
    final List<String> chain;
    final int code;
    final String text;
    final Fields headers;
    volatile long received;
    Info(List<String> chain, int code, String text, Fields headers) { this.chain = new ArrayList<>(chain); this.code = code; this.text = text; this.headers = headers; }
    @Override public String getUrl() { return chain.get(chain.size() - 1); }
    @Override public List<String> getUrlChain() { return Collections.unmodifiableList(chain); }
    @Override public int getHttpStatusCode() { return code; }
    @Override public String getHttpStatusText() { return text; }
    @Override public HeaderBlock getHeaders() { return headers; }
    @Override public boolean wasCached() { return false; }
    @Override public String getNegotiatedProtocol() { return "http/1.1"; }
    @Override public long getReceivedByteCount() { return received; }
    @Override public String toString() { return "UrlResponseInfo[" + getUrl() + "]: urlChain = " + chain + ", httpStatus = " + code + " " + text + ", headers = " + headers + ", receivedByteCount = " + received; }
  }

  private static final class Failed extends NetworkException {
    private final int code;
    private final boolean retry;
    Failed(String name, int code, int internal, boolean retry, Throwable cause) {
      super("Exception in CronetUrlRequest: net::ERR_" + name + ", ErrorCode=" + code + ", InternalErrorCode=" + internal + ", Retryable=" + retry, cause);
      this.code = code;
      this.retry = retry;
    }
    @Override public int getErrorCode() { return code; }
    @Override public boolean isImmediatelyRetryable() { return retry; }
  }
  private static final class Thrown extends CallbackException {
    Thrown(String message, Throwable cause) { super(message, cause); }
  }

  private static final int NEW = 0, BUSY = 1, REDIRECT = 2, READY = 3, DONE = 4; // the app owes a followRedirect or a read

  private final Maker made;
  private final List<String> chain = new ArrayList<>();
  private String method, next;
  private UploadDataProvider upload;
  private int state = NEW;
  private int status = Status.INVALID;
  private boolean canceled;
  private HttpURLConnection connection;
  private InputStream in;
  private Info info;

  HttpRequest(Maker made) {
    this.made = made;
    method = made.method == null ? "GET" : made.method;
    upload = made.upload;
  }

  @Override public String getHttpMethod() { return made.method == null ? "GET" : made.method; }
  @Override public HeaderBlock getHeaders() { return made.headers; }
  @Override public boolean isCacheDisabled() { return made.uncached; }
  @Override public boolean isDirectExecutorAllowed() { return made.direct; }
  @Override public int getPriority() { return made.priority; }
  @Override public boolean hasTrafficStatsTag() { return made.tag != null; }
  @Override public int getTrafficStatsTag() { return set(made.tag, "TrafficStatsTag"); }
  @Override public boolean hasTrafficStatsUid() { return made.uid != null; }
  @Override public int getTrafficStatsUid() { return set(made.uid, "TrafficStatsUid"); }
  private static int set(Integer value, String name) {
    if (value == null) throw new IllegalStateException(name + " is not set");
    return value;
  }

  // ---- calls of the app ----

  @Override public synchronized void start() {
    if (state != NEW) throw new IllegalStateException("Request is already started.");
    if (made.engine.down) throw new IllegalStateException("Engine is shut down.");
    URL url;
    try { url = new URL(made.url); } catch (MalformedURLException e) { throw new IllegalArgumentException("Invalid URL: " + made.url); }
    if (upload != null && made.headers.get("Content-Type") == null) throw new IllegalArgumentException("Requests with upload data must have a Content-Type.");
    state = BUSY;
    made.engine.running.incrementAndGet();
    NET.execute(() -> send(url));
  }

  @Override public synchronized void followRedirect() {
    if (state == DONE) return;
    if (state != REDIRECT) throw new IllegalStateException("No redirect to follow.");
    state = BUSY;
    String to = next;
    NET.execute(() -> {
      try { send(new URL(to)); } catch (MalformedURLException e) { fail(new Failed("INVALID_URL", NetworkException.ERROR_OTHER, -300, false, e)); }
    });
  }

  @Override public synchronized void read(ByteBuffer into) {
    if (!into.hasRemaining()) throw new IllegalArgumentException("ByteBuffer is already full.");
    if (!into.isDirect()) throw new IllegalArgumentException("byteBuffer must be a direct ByteBuffer.");
    if (state == DONE) return;
    if (state != READY) throw new IllegalStateException("Unexpected read attempt.");
    state = BUSY;
    status = Status.READING_RESPONSE;
    NET.execute(() -> receive(into));
  }

  @Override public void cancel() {
    HttpURLConnection c;
    synchronized (this) {
      if (state == NEW || state == DONE || canceled) return;
      canceled = true;
      c = connection;
    }
    NET.execute(() -> {
      if (c != null) c.disconnect();
      finish(() -> made.callback.onCanceled(this, info));
    });
  }
  @Override public synchronized boolean isDone() { return state == DONE; }
  @Override public void getStatus(StatusListener listener) {
    int now;
    synchronized (this) { now = state == DONE || state == NEW ? Status.INVALID : state == BUSY ? status : Status.IDLE; }
    made.executor.execute(() -> listener.onStatus(now));
  }

  // ---- the network thread ----

  private void send(URL url) {
    try {
      HttpURLConnection c = (HttpURLConnection) made.engine.openConnection(url);
      synchronized (this) {
        if (canceled) return;
        connection = c;
        status = Status.CONNECTING;
      }
      chain.add(url.toExternalForm());
      c.setInstanceFollowRedirects(false);
      c.setRequestMethod(method);
      c.setRequestProperty("Accept-Encoding", "gzip");
      for (Map.Entry<String, String> h : made.headers.getAsList()) {
        if (upload == null && h.getKey().equalsIgnoreCase("Content-Type") && made.upload != null) continue; // the body stayed behind
        c.setRequestProperty(h.getKey(), h.getValue());
      }
      if (upload != null) put(c);
      synchronized (this) { status = Status.WAITING_FOR_RESPONSE; }
      int code = c.getResponseCode();
      Fields headers = new Fields();
      for (int i = 0; ; i++) {
        String name = c.getHeaderFieldKey(i), value = c.getHeaderField(i);
        if (value == null) break;
        if (name != null) headers.add(name, value);
      }
      info = new Info(chain, code, c.getResponseMessage() == null ? "" : c.getResponseMessage(), headers);
      String to = code == 301 || code == 302 || code == 303 || code == 307 || code == 308 ? headers.get("Location") : null;
      if (to != null) {
        if (chain.size() > 20) { fail(new Failed("TOO_MANY_REDIRECTS", NetworkException.ERROR_OTHER, -310, false, null)); return; }
        String target = new URL(url, to).toExternalForm();
        if (code == 303 && !method.equals("HEAD") || (code == 301 || code == 302) && method.equals("POST")) {
          method = "GET";
          upload = null;
        }
        c.disconnect();
        synchronized (this) { next = target; }
        step(REDIRECT, () -> made.callback.onRedirectReceived(this, info, target));
        return;
      }
      InputStream body = code >= 400 ? c.getErrorStream() : c.getInputStream();
      in = body == null ? new java.io.ByteArrayInputStream(new byte[0]) : "gzip".equalsIgnoreCase(headers.get("Content-Encoding")) && !method.equals("HEAD") ? new GZIPInputStream(body) : body;
      step(READY, () -> made.callback.onResponseStarted(this, info));
    } catch (HttpException e) { fail(e);
    } catch (IOException e) { fail(network(e)); }
  }

  private void receive(ByteBuffer into) {
    try {
      byte[] bytes = new byte[Math.min(into.remaining(), 32768)];
      int n = in.read(bytes);
      if (n < 0) {
        in.close();
        finish(() -> made.callback.onSucceeded(this, info));
        return;
      }
      into.put(bytes, 0, n);
      info.received += n;
      step(READY, () -> made.callback.onReadCompleted(this, info, into));
    } catch (IOException e) { fail(network(e)); }
  }

  /** Answers of the app's body, which it may give on any thread. */
  private static final class Sink extends UploadDataSink {
    private boolean told, last;
    private Exception error;
    private synchronized void tell(boolean end, Exception e) { told = true; last = end; error = e; notifyAll(); }
    @Override public void onReadSucceeded(boolean end) { tell(end, null); }
    @Override public void onReadError(Exception e) { tell(false, e); }
    @Override public void onRewindSucceeded() { tell(false, null); }
    @Override public void onRewindError(Exception e) { tell(false, e); }
    synchronized boolean await() throws HttpException {
      try { while (!told) wait(); } catch (InterruptedException e) { throw new Thrown("Interrupted", e); }
      told = false;
      if (error != null) throw new Thrown("Exception received from UploadDataProvider", error);
      return last;
    }
  }
  private interface Ask { void run() throws Exception; }
  private boolean ask(Sink sink, Ask what) throws HttpException {
    try { made.uploader.execute(() -> { try { what.run(); } catch (Exception e) { sink.onReadError(e); } }); }
    catch (RejectedExecutionException e) { throw new Thrown("Exception received from UploadDataProvider", e); }
    return sink.await();
  }

  private void put(HttpURLConnection c) throws IOException {
    Sink sink = new Sink();
    if (chain.size() > 1) ask(sink, () -> upload.rewind(sink));
    long length = upload.getLength();
    c.setDoOutput(true);
    if (length >= 0) c.setFixedLengthStreamingMode(length);
    else c.setChunkedStreamingMode(0);
    try (OutputStream out = c.getOutputStream()) {
      ByteBuffer piece = ByteBuffer.allocateDirect(16384);
      byte[] bytes = new byte[16384];
      long sent = 0;
      boolean last = false;
      while (length >= 0 ? sent < length : !last) {
        piece.clear();
        last = ask(sink, () -> upload.read(sink, piece));
        if (last && length >= 0) throw new Thrown("Exception received from UploadDataProvider", new IllegalArgumentException("Non-chunked upload can't have last read"));
        piece.flip();
        int n = piece.remaining();
        piece.get(bytes, 0, n);
        out.write(bytes, 0, n);
        sent += n;
      }
    }
  }

  // ---- callbacks ----

  /** Hands the request back to the app, which may go on from inside the callback. */
  private void step(int to, Ask callback) {
    synchronized (this) {
      if (canceled || state == DONE) return;
      state = to;
    }
    app(() -> {
      synchronized (this) { if (canceled || state == DONE) return; }
      try { callback.run(); }
      catch (Exception e) { fail(new Thrown("Exception received from UrlRequest.Callback", e)); }
    });
  }

  private void finish(Runnable callback) {
    synchronized (this) {
      if (state == DONE) return;
      state = DONE;
    }
    made.engine.running.decrementAndGet();
    if (made.upload != null) made.uploader.execute(() -> {
      try { made.upload.close(); } catch (IOException e) { android.util.Log.e("HttpEngine", "Exception when closing uploadDataProvider", e); }
    });
    app(callback);
  }

  private void app(Runnable callback) {
    Thread here = Thread.currentThread();
    try {
      made.executor.execute(() -> {
        if (!made.direct && Thread.currentThread() == here) throw new InlineExecutionProhibitedException();
        callback.run();
      });
    } catch (InlineExecutionProhibitedException e) {
      synchronized (this) { if (state != DONE) made.engine.running.decrementAndGet(); state = DONE; }
      new Thread(() -> made.callback.onFailed(this, info, new Failed("FAILED", NetworkException.ERROR_OTHER, -2, false, e)), "HttpEngineFailed").start();
    } catch (RejectedExecutionException e) {
      android.util.Log.e("HttpEngine", "Exception posting task to executor", e);
      synchronized (this) { if (state != DONE) made.engine.running.decrementAndGet(); state = DONE; }
    }
  }

  private void fail(HttpException error) {
    synchronized (this) { if (canceled) return; }
    finish(() -> made.callback.onFailed(this, info, error));
  }

  private static native boolean online();
  private static HttpException network(IOException e) {
    if (e instanceof HttpException) return (HttpException) e;
    if (!online()) return new Failed("INTERNET_DISCONNECTED", NetworkException.ERROR_INTERNET_DISCONNECTED, -106, false, e);
    if (e instanceof UnknownHostException) return new Failed("NAME_NOT_RESOLVED", NetworkException.ERROR_HOSTNAME_NOT_RESOLVED, -105, false, e);
    if (e instanceof SocketTimeoutException) return new Failed("CONNECTION_TIMED_OUT", NetworkException.ERROR_CONNECTION_TIMED_OUT, -118, true, e);
    if (e instanceof ConnectException) return new Failed("CONNECTION_REFUSED", NetworkException.ERROR_CONNECTION_REFUSED, -102, false, e);
    if (e instanceof SocketException) return new Failed("CONNECTION_RESET", NetworkException.ERROR_CONNECTION_RESET, -101, true, e);
    return new Failed("FAILED", NetworkException.ERROR_OTHER, -2, false, e);
  }
}
