package dev.apksim.peer;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/**
 * An exported provider another app reaches through its ContentResolver (docs/multi-app.md phase 4): a table of notes
 * at content://dev.apksim.peer.notes/notes (query, insert, update, delete, getType), a file at .../file, and call
 * "whoami", which answers who called it as the provider sees it (Binder.getCallingUid, getCallingPackage), and how the
 * two apps' signatures compare; "types" answers the classes of what it was given, the
 * thread, and the package that asked last for each of the others.
 */
public class PeerProvider extends ContentProvider {
  private final List<String> notes = new ArrayList<>();
  private final Map<String, String> callers = new TreeMap<>();  // by what was asked
  private ContentValues inserted;

  @Override
  public boolean onCreate() {
    notes.add("first note");
    return true;
  }

  @Override
  public synchronized Cursor query(Uri uri, String[] projection, String selection, String[] args, String sort) {
    callers.put("query", getCallingPackage());
    MatrixCursor c = new MatrixCursor(new String[] {"_id", "text", "weight"});
    for (int i = 0; i < notes.size(); i++) {
      if (notes.get(i) == null) continue;
      c.addRow(new Object[] {(long) i + 1, notes.get(i), 0.5 * (i + 1)});
    }
    return c;
  }

  @Override
  public String getType(Uri uri) {
    return uri.getPath() != null && uri.getPath().startsWith("/file") ? "text/plain" : "vnd.android.cursor.dir/vnd.dev.apksim.note";
  }

  @Override
  public synchronized Uri insert(Uri uri, ContentValues values) {
    callers.put("insert", getCallingPackage());
    inserted = values;
    notes.add(values.getAsString("text"));
    return Uri.withAppendedPath(uri, String.valueOf(notes.size()));
  }

  @Override
  public synchronized int update(Uri uri, ContentValues values, String selection, String[] args) {
    callers.put("update", getCallingPackage());
    int id = Integer.parseInt(uri.getLastPathSegment()) - 1;
    if (id < 0 || id >= notes.size() || notes.get(id) == null) return 0;
    notes.set(id, values.getAsString("text"));
    return 1;
  }

  @Override
  public synchronized int delete(Uri uri, String selection, String[] args) {
    callers.put("delete", getCallingPackage());
    int id = Integer.parseInt(uri.getLastPathSegment()) - 1;
    if (id < 0 || id >= notes.size() || notes.get(id) == null) return 0;
    notes.set(id, null);
    return 1;
  }

  @Override
  public Bundle call(String method, String arg, Bundle extras) {
    Bundle b = new Bundle();
    if ("whoami".equals(method)) {
      PackageManager pm = getContext().getPackageManager();
      b.putString("uid", pm.getNameForUid(Binder.getCallingUid()));
      b.putBoolean("other", Binder.getCallingUid() != android.os.Process.myUid());
      b.putString("package", getCallingPackage());
      b.putString("signed", pm.checkSignatures(Binder.getCallingUid(), android.os.Process.myUid()) + " by uid, "
          + pm.checkSignatures(getCallingPackage(), getContext().getPackageName()) + " by name");
      try {
        b.putBoolean("sameUid", pm.getApplicationInfo(getCallingPackage(), 0).uid == Binder.getCallingUid());
      } catch (PackageManager.NameNotFoundException hidden) {
        // not the same
      }
    }
    if ("types".equals(method)) {  // of the values of the last insert, and of this call's extras
      Map<String, String> types = new TreeMap<>();
      for (String key : inserted.keySet()) types.put(key, type(inserted.get(key)));
      for (String key : extras.keySet()) types.put("extra " + key, type(extras.get(key)));
      b.putString("types", types.toString());
      b.putString("callers", callers.toString());
      b.putBoolean("main", Looper.getMainLooper().isCurrentThread());
    }
    return b;
  }

  private static String type(Object value) {
    return value == null ? "null" : value.getClass().getSimpleName();
  }

  @Override
  public synchronized ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
    callers.put("read", getCallingPackage());
    File f = new File(getContext().getFilesDir(), "shared.txt");
    try (FileOutputStream o = new FileOutputStream(f)) {
      o.write("a file from the peer's provider".getBytes(StandardCharsets.UTF_8));
    } catch (IOException e) {
      throw new FileNotFoundException(e.toString());
    }
    return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY);
  }
}
