package android.media;

import android.content.ComponentName;
import android.content.ContentUris;
import android.content.Context;
import android.content.ServiceConnection;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;

/** Tells the media store of a file. The store reads the shared folders at every query, so a scan only finds the row that is there. */
public class MediaScannerConnection implements ServiceConnection {
  private final Context context;
  private final MediaScannerConnectionClient client;
  private boolean connected;

  public interface OnScanCompletedListener { void onScanCompleted(String path, Uri uri); }
  public interface MediaScannerConnectionClient extends OnScanCompletedListener { void onMediaScannerConnected(); }

  public MediaScannerConnection(Context context, MediaScannerConnectionClient client) { this.context = context; this.client = client; }
  public void connect() { new Handler(Looper.getMainLooper()).post(() -> onServiceConnected(null, null)); }
  public void disconnect() { connected = false; }
  public synchronized boolean isConnected() { return connected; }
  public void scanFile(String path, String mimeType) { if (!connected) throw new IllegalStateException("not connected to MediaScannerService"); scanFile(context, new String[]{path}, new String[]{mimeType}, client); }
  public static void scanFile(Context context, String[] paths, String[] mimeTypes, OnScanCompletedListener callback) {
    new Thread(() -> { for (String path : paths) { Uri uri = find(context, path); if (callback != null) callback.onScanCompleted(path, uri); } }, "MediaScannerConnection").start();
  }
  private static Uri find(Context context, String path) {
    Uri files = Uri.parse("content://media/external/file");
    android.os.Bundle res = context.getContentResolver().call(files, "scan_file", path, null);
    if (res != null) {
      Uri scanned = res.getParcelable(android.content.Intent.EXTRA_STREAM);
      if (scanned != null) return scanned;
    }
    try (Cursor c = context.getContentResolver().query(files, new String[]{"_id"}, "_data=?", new String[]{path}, null)) {
      return c != null && c.moveToFirst() ? ContentUris.withAppendedId(files, c.getLong(0)) : null;
    }
  }
  @Override public void onServiceConnected(ComponentName className, IBinder service) { connected = true; if (client != null) client.onMediaScannerConnected(); }
  @Override public void onServiceDisconnected(ComponentName className) { connected = false; }
}
