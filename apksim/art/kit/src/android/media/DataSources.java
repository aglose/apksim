package android.media;

import android.content.ContentResolver;
import android.content.Context;
import android.content.res.AssetFileDescriptor;
import android.net.Uri;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Map;

/** Checks and HTTP download helper shared by classes that open local or remote media. */
final class DataSources {
  private static final int MAX_HTTP_BYTES = 64 << 20;

  private DataSources() {}

  static String scheme(Uri uri) { return uri.getScheme() == null ? "file" : uri.getScheme(); }

  static boolean isHttp(String path) {
    return path != null && (path.startsWith("http://") || path.startsWith("https://"));
  }

  /** Throws what opening it would, and leaves nothing open. */
  static void open(Context context, Uri uri) throws IOException {
    String scheme = scheme(uri);
    if (scheme.equals(ContentResolver.SCHEME_FILE)) { path(uri.getPath()); return; }
    if (scheme.startsWith("http") || scheme.equals("rtsp") || scheme.equals("data")) return; // read when it is prepared
    AssetFileDescriptor fd = context.getContentResolver().openAssetFileDescriptor(uri, "r");
    if (fd == null) throw new FileNotFoundException(uri.toString());
    fd.close();
  }

  static void path(String path) throws IOException {
    if (isHttp(path) || path.startsWith("rtsp://")) return;
    File file = new File(path.startsWith("file://") ? Uri.parse(path).getPath() : path);
    if (!file.exists()) throw new FileNotFoundException(path + ": open failed: ENOENT (No such file or directory)");
  }

  static MediaDataSource download(String url, Map<String, String> headers) throws IOException {
    HttpURLConnection conn = (HttpURLConnection) new URL(url).openConnection();
    conn.setConnectTimeout(10_000);
    conn.setReadTimeout(15_000);
    conn.setInstanceFollowRedirects(true);
    if (headers != null) {
      for (Map.Entry<String, String> e : headers.entrySet()) {
        if (e.getKey() != null && e.getValue() != null) conn.setRequestProperty(e.getKey(), e.getValue());
      }
    }
    try {
      int code = conn.getResponseCode();
      if (code < 200 || code >= 300) throw new IOException("HTTP " + code + " for " + url);
      ByteArrayOutputStream out = new ByteArrayOutputStream();
      byte[] buf = new byte[16384];
      try (InputStream in = conn.getInputStream()) {
        int n;
        while ((n = in.read(buf)) >= 0) {
          if (out.size() + n > MAX_HTTP_BYTES) throw new IOException("Remote media too large");
          out.write(buf, 0, n);
        }
      }
      byte[] data = out.toByteArray();
      return new MediaDataSource() {
        @Override public int readAt(long position, byte[] buffer, int offset, int size) {
          if (position < 0 || position >= data.length) return -1;
          int count = (int) Math.min(size, data.length - position);
          System.arraycopy(data, (int) position, buffer, offset, count);
          return count;
        }
        @Override public long getSize() { return data.length; }
        @Override public void close() {}
      };
    } finally {
      conn.disconnect();
    }
  }
}
