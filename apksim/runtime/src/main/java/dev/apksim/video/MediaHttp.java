package dev.apksim.video;

import android.media.MediaHTTPConnection;
import android.os.Binder;
import android.os.IBinder;
import dev.apksim.net.Net;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.net.HttpCookie;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;

/** Spool one finite HTTP source for the same positional reads as a local file. No native IMemory needed. */
@Implements(value = MediaHTTPConnection.class, isInAndroidSdk = false)
public class MediaHttp extends org.robolectric.shadows.ShadowBinder {
  private static final int LIMIT = 256 << 20;
  private MediaInput input;
  private String uri, type;
  private final Binder memory = new Binder();
  private final byte[] block = new byte[65536];

  static boolean accepts(String path) {
    return path != null && (path.regionMatches(true, 0, "http://", 0, 7) || path.regionMatches(true, 0, "https://", 0, 8));
  }

  static MediaInput open(String path, Map<String, String> headers, List<HttpCookie> cookies) throws IOException {
    return download(path, headers, cookies, null);
  }

  private static MediaInput download(String path, Map<String, String> headers, List<HttpCookie> cookies,
      MediaHttp owner) throws IOException {
    if (!accepts(path)) throw new IOException("Expected an HTTP media URL");
    long start = System.nanoTime();
    HttpURLConnection c = (HttpURLConnection) Net.openConnection(new URL(path));
    try {
      // Do not forward application headers or cookies to a redirect target.
      if ((headers != null && !headers.isEmpty()) || (cookies != null && !cookies.isEmpty())) {
        c.setInstanceFollowRedirects(false);
      }
      c.setConnectTimeout(10000);
      c.setReadTimeout(15000);
      if (headers != null) headers.forEach(c::setRequestProperty);
      if (cookies != null && !cookies.isEmpty()) {
        c.setRequestProperty("Cookie", cookies.stream().map(HttpCookie::toString).collect(Collectors.joining("; ")));
      }
      int status = c.getResponseCode();
      if (status != 200) throw new IOException("HTTP media response " + status);
      long size = c.getContentLengthLong();
      if (size > LIMIT) throw new IOException("HTTP media exceeds 256 MiB");
      if (owner != null) {
        owner.uri = c.getURL().toString();
        owner.type = c.getContentType();
      }
      try (InputStream stream = c.getInputStream()) {
        File temp = File.createTempFile("apksim-media-", ".tmp");
        try {
          RandomAccessFile file = new RandomAccessFile(temp, "rw");
          try {
            byte[] buf = new byte[65536];
            long count = 0;
            for (int n; (n = stream.read(buf)) >= 0; ) {
              if (Thread.currentThread().isInterrupted() || System.nanoTime() - start > 30000000000L)
                throw new java.io.InterruptedIOException("HTTP media download cancelled or timed out");
              if ((count += n) > LIMIT) throw new IOException("HTTP media exceeds 256 MiB");
              file.write(buf, 0, n);
            }
            if (size >= 0 && size != count) throw new IOException("Short HTTP media response");
            return new MediaInput(file, null, null, 0, count);
          } catch (Throwable t) {
            file.close();
            throw t;
          }
        } finally {
          temp.delete();  // the open descriptor alone keeps it alive
        }
      }
    } finally {
      c.disconnect();
    }
  }

  @Implementation protected static void __staticInitializer__() {}

  @Implementation
  protected synchronized IBinder connect(String url, String rawHeaders) {
    disconnect();
    Map<String, String> headers = new java.util.HashMap<>();
    if (rawHeaders != null) for (String line : rawHeaders.split("\r?\n")) {
      int colon = line.indexOf(':');
      if (colon > 0) headers.put(line.substring(0, colon).trim(), line.substring(colon + 1).trim());
    }
    try {
      input = download(url, headers, null, this);
      return memory;
    } catch (IOException | IllegalArgumentException e) {
      disconnect();
      return null;
    }
  }

  @Implementation protected synchronized long getSize() { return input == null ? -1 : input.length(); }
  @Implementation protected synchronized String getUri() { return uri; }
  @Implementation protected synchronized String getMIMEType() { return type == null ? "application/octet-stream" : type; }

  @Implementation
  protected synchronized int native_readAt(long offset, int size) {
    if (input == null || size < 0 || offset < 0) return -1;
    try {
      return Math.max(0, input.read(offset, block, 0, Math.min(size, block.length)));
    } catch (IOException e) {
      return -1;
    }
  }

  @Implementation
  protected synchronized void disconnect() {
    if (input != null) {
      try { input.close(); } catch (IOException ignored) {}
      input = null;
    }
    uri = type = null;
  }

  @Implementation protected void native_finalize() { disconnect(); }
}
