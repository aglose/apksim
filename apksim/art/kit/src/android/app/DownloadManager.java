package android.app;

import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Environment;
import android.os.ParcelFileDescriptor;
import android.util.Pair;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.List;
import java.util.TreeMap;

/** Downloads, fetched on a thread of the app while it runs. Without a network they wait for one, as on a phone. */
public class DownloadManager {
  public static final String ACTION_DOWNLOAD_COMPLETE = "android.intent.action.DOWNLOAD_COMPLETE",
      ACTION_NOTIFICATION_CLICKED = "android.intent.action.DOWNLOAD_NOTIFICATION_CLICKED",
      ACTION_VIEW_DOWNLOADS = "android.intent.action.VIEW_DOWNLOADS", COLUMN_BYTES_DOWNLOADED_SO_FAR = "bytes_so_far",
      COLUMN_DESCRIPTION = "description", COLUMN_ID = "_id",
      COLUMN_LAST_MODIFIED_TIMESTAMP = "last_modified_timestamp", COLUMN_LOCAL_FILENAME = "local_filename",
      COLUMN_LOCAL_URI = "local_uri", COLUMN_MEDIAPROVIDER_URI = "mediaprovider_uri", COLUMN_MEDIA_TYPE = "media_type",
      COLUMN_REASON = "reason", COLUMN_STATUS = "status", COLUMN_TITLE = "title",
      COLUMN_TOTAL_SIZE_BYTES = "total_size", COLUMN_URI = "uri", EXTRA_DOWNLOAD_ID = "extra_download_id",
      EXTRA_NOTIFICATION_CLICK_DOWNLOAD_IDS = "extra_click_download_ids",
      INTENT_EXTRAS_SORT_BY_SIZE = "android.app.DownloadManager.extra_sortBySize";
  public static final int ERROR_CANNOT_RESUME = 1008, ERROR_DEVICE_NOT_FOUND = 1007, ERROR_FILE_ALREADY_EXISTS = 1009,
      ERROR_FILE_ERROR = 1001, ERROR_HTTP_DATA_ERROR = 1004, ERROR_INSUFFICIENT_SPACE = 1006,
      ERROR_TOO_MANY_REDIRECTS = 1005, ERROR_UNHANDLED_HTTP_CODE = 1002, ERROR_UNKNOWN = 1000,
      PAUSED_QUEUED_FOR_WIFI = 3, PAUSED_UNKNOWN = 4, PAUSED_WAITING_FOR_NETWORK = 2, PAUSED_WAITING_TO_RETRY = 1,
      STATUS_FAILED = 16, STATUS_PAUSED = 4, STATUS_PENDING = 1, STATUS_RUNNING = 2, STATUS_SUCCESSFUL = 8;
  private static final String[] COLUMNS = {COLUMN_ID, "local_filename", COLUMN_MEDIAPROVIDER_URI, "destination", COLUMN_TITLE, COLUMN_DESCRIPTION, COLUMN_URI, COLUMN_STATUS, "hint",
      COLUMN_MEDIA_TYPE, COLUMN_TOTAL_SIZE_BYTES, COLUMN_LAST_MODIFIED_TIMESTAMP, COLUMN_BYTES_DOWNLOADED_SO_FAR, "allow_write", COLUMN_LOCAL_URI, COLUMN_REASON};

  public static class Request {
    public static final int NETWORK_MOBILE = 1, NETWORK_WIFI = 2, VISIBILITY_HIDDEN = 2, VISIBILITY_VISIBLE = 0,
        VISIBILITY_VISIBLE_NOTIFY_COMPLETED = 1, VISIBILITY_VISIBLE_NOTIFY_ONLY_COMPLETION = 3;
    private final Uri uri;
    private final List<Pair<String, String>> headers = new ArrayList<>();
    private Uri destination;
    private CharSequence title, description;
    private String type;

    public Request(Uri uri) {
      if (uri == null) throw new NullPointerException();
      String scheme = uri.getScheme();
      if (scheme == null || !scheme.equals("http") && !scheme.equals("https")) throw new IllegalArgumentException("Can only download HTTP/HTTPS URIs: " + uri);
      this.uri = uri;
    }
    public Request setDestinationUri(Uri to) { destination = to; return this; }
    public Request setDestinationInExternalFilesDir(Context context, String dir, String path) { return into(context.getExternalFilesDir(dir), path, dir); }
    public Request setDestinationInExternalPublicDir(String dir, String path) { return into(Environment.getExternalStoragePublicDirectory(dir), path, dir); }
    private Request into(File dir, String path, String name) {
      if (dir == null) throw new IllegalStateException("Failed to get external storage files directory");
      if (dir.exists() ? !dir.isDirectory() : !dir.mkdirs()) throw new IllegalStateException("Unable to create directory: " + dir.getAbsolutePath());
      if (path == null) throw new NullPointerException("subPath cannot be null");
      destination = Uri.withAppendedPath(Uri.fromFile(dir), path);
      return this;
    }
    public Request addRequestHeader(String name, String value) {
      if (name == null) throw new NullPointerException("header cannot be null");
      if (name.contains(":")) throw new IllegalArgumentException("header may not contain ':'");
      headers.add(Pair.create(name, value == null ? "" : value));
      return this;
    }
    public Request setTitle(CharSequence to) { title = to; return this; }
    public Request setDescription(CharSequence to) { description = to; return this; }
    public Request setMimeType(String to) { type = to; return this; }
    // This device has one network, unmetered and at home, and is on a charger. Its notifications and Downloads app are not simulated.
    public Request setAllowedNetworkTypes(int flags) { return this; }
    public Request setAllowedOverRoaming(boolean allowed) { return this; }
    public Request setAllowedOverMetered(boolean allowed) { return this; }
    public Request setRequiresCharging(boolean required) { return this; }
    public Request setRequiresDeviceIdle(boolean required) { return this; }
    public Request setVisibleInDownloadsUi(boolean visible) { return this; }
    public Request setNotificationVisibility(int visibility) { return this; }
    public Request setShowRunningNotification(boolean show) { return this; }
    public void allowScanningByMediaScanner() {}
  }

  public static class Query {
    private long[] ids;
    private Integer status;
    public Query() {}
    public Query setFilterById(long... ids) { this.ids = ids; return this; }
    public Query setFilterByStatus(int flags) { status = flags; return this; }
  }

  private static final class Row {
    long id, total = -1, done, changed = System.currentTimeMillis();
    int status = STATUS_PENDING, reason;
    Request request;
    File file;
    String type;
    boolean removed;
  }

  private final Context context;
  private final TreeMap<Long, Row> rows = new TreeMap<>();
  private long last;

  DownloadManager(Context context) { this.context = context; }
  private static native boolean online();

  public long enqueue(Request request) {
    if (context.checkSelfPermission(android.Manifest.permission.INTERNET) != 0) throw new SecurityException("Need INTERNET permission to download");
    Row row = new Row();
    row.request = request;
    row.type = request.type;
    synchronized (rows) {
      row.id = ++last;
      rows.put(row.id, row);
      String name = request.uri.getLastPathSegment();
      row.file = request.destination != null ? new File(request.destination.getPath()) : new File(new File(context.getDataDir(), "downloads"), row.id + "-" + (name == null ? "downloadfile" : name));
    }
    if (online()) { // else it stays pending
      Thread t = new Thread(() -> fetch(row), "DownloadManager");
      t.setDaemon(true);
      t.start();
    }
    return row.id;
  }
  private void state(Row row, int status, int reason) {
    synchronized (rows) {
      row.status = status;
      row.reason = reason;
      row.changed = System.currentTimeMillis();
    }
    if (status == STATUS_SUCCESSFUL || status == STATUS_FAILED)
      context.sendBroadcast(new Intent(ACTION_DOWNLOAD_COMPLETE).setPackage(context.getPackageName()).putExtra(EXTRA_DOWNLOAD_ID, row.id));
  }
  private void fetch(Row row) {
    state(row, STATUS_RUNNING, 0);
    HttpURLConnection c = null;
    try {
      c = (HttpURLConnection) new URL(row.request.uri.toString()).openConnection();
      c.setConnectTimeout(20000);
      c.setReadTimeout(20000);
      for (Pair<String, String> h : row.request.headers) c.addRequestProperty(h.first, h.second);
      int code = c.getResponseCode();
      if (code != 200) {
        state(row, STATUS_FAILED, code >= 400 && code < 600 ? code : ERROR_UNHANDLED_HTTP_CODE);
        return;
      }
      if (row.type == null && c.getContentType() != null) row.type = c.getContentType().split(";")[0].trim();
      row.total = c.getContentLength();
      File dir = row.file.getParentFile();
      if (!dir.isDirectory() && !dir.mkdirs()) throw new FileNotFoundException(dir.getPath());
      if (row.request.destination != null && row.file.exists()) { state(row, STATUS_FAILED, ERROR_FILE_ALREADY_EXISTS); return; }
      byte[] part = new byte[8192];
      try (InputStream in = c.getInputStream(); OutputStream out = new FileOutputStream(row.file)) {
        for (int n; !row.removed && (n = in.read(part)) > 0; ) {
          out.write(part, 0, n);
          synchronized (rows) { row.done += n; row.changed = System.currentTimeMillis(); }
        }
      }
      if (row.removed) { row.file.delete(); return; }
      row.total = row.done;
      state(row, STATUS_SUCCESSFUL, 0);
    } catch (FileNotFoundException e) {
      state(row, STATUS_FAILED, ERROR_FILE_ERROR);
    } catch (IOException e) {
      android.util.Log.w("DownloadManager", "download " + row.id + " waits: " + e);
      state(row, STATUS_PAUSED, PAUSED_WAITING_TO_RETRY);
    } finally {
      if (c != null) c.disconnect();
    }
  }

  private Uri uri(Row row) { return Uri.parse("content://downloads/my_downloads/" + row.id); }
  public Cursor query(Query q) {
    MatrixCursor out = new MatrixCursor(COLUMNS);
    synchronized (rows) {
      List<Row> found = new ArrayList<>();
      for (Row row : rows.values()) {
        boolean wanted = q.ids == null;
        if (!wanted) for (long id : q.ids) wanted |= id == row.id;
        if (wanted && (q.status == null || (q.status & row.status) != 0)) found.add(row);
      }
      found.sort((a, b) -> Long.compare(b.changed, a.changed));
      for (Row row : found) {
        Uri local = row.request.destination != null ? row.request.destination : row.status == STATUS_SUCCESSFUL ? uri(row) : null;
        out.addRow(new Object[]{row.id, row.status == STATUS_SUCCESSFUL ? row.file.getPath() : null, null, row.request.destination == null ? 2 : 4,
            row.request.title == null ? row.file.getName() : row.request.title.toString(), row.request.description == null ? "" : row.request.description.toString(), row.request.uri.toString(),
            row.status, row.request.destination, row.type, row.total, row.changed, row.done, 0, local == null ? null : local.toString(), row.reason});
      }
    }
    return out;
  }
  private Row done(long id) {
    synchronized (rows) {
      Row row = rows.get(id);
      return row == null || row.status != STATUS_SUCCESSFUL ? null : row;
    }
  }
  public int remove(long... ids) {
    if (ids == null || ids.length == 0) throw new IllegalArgumentException("input param 'ids' can't be null");
    int n = 0;
    synchronized (rows) {
      for (long id : ids) {
        Row row = rows.remove(id);
        if (row == null) continue;
        n++;
        row.removed = true;
        if (row.status == STATUS_SUCCESSFUL) row.file.delete();
      }
    }
    return n;
  }
  public ParcelFileDescriptor openDownloadedFile(long id) throws FileNotFoundException {
    Row row = done(id);
    if (row == null) throw new FileNotFoundException("No such download: " + id);
    return ParcelFileDescriptor.open(row.file, ParcelFileDescriptor.MODE_READ_ONLY);
  }
  public Uri getUriForDownloadedFile(long id) {
    Row row = done(id);
    return row == null ? null : Uri.parse("content://downloads/all_downloads/" + id);
  }
  public String getMimeTypeForDownloadedFile(long id) {
    Row row = done(id);
    return row == null ? null : row.type;
  }
  public static Long getMaxBytesOverMobile(Context context) { return null; }
  public static Long getRecommendedMaxBytesOverMobile(Context context) { return null; }
  public long addCompletedDownload(String title, String description, boolean scannable, String type, String path, long length, boolean notify) {
    if (title == null || title.isEmpty() || description == null || description.isEmpty() || path == null || path.isEmpty() || type == null || type.isEmpty() || length < 0)
      throw new IllegalArgumentException("title, description, path, mimetype and a length are needed");
    Row row = new Row();
    row.request = new Request(Uri.parse("http://non-downloadmanager-download")).setTitle(title).setDescription(description).setDestinationUri(Uri.fromFile(new File(path)));
    row.file = new File(path);
    row.type = type;
    row.total = row.done = length;
    row.status = STATUS_SUCCESSFUL;
    synchronized (rows) {
      row.id = ++last;
      rows.put(row.id, row);
    }
    return row.id;
  }
  public long addCompletedDownload(String title, String description, boolean scannable, String type, String path, long length, boolean notify, Uri uri, Uri referer) {
    return addCompletedDownload(title, description, scannable, type, path, length, notify);
  }
}
