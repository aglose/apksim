package com.android.documentsui;

import com.android.externalstorage.ExternalStorageProvider;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;
import java.util.ArrayList;
import java.util.List;

/**
 * Files picked on the Mac, for the app to read as content://dev.apksim.files/N/NAME. The engine has each at a guest path
 * of its own, where nothing can write it.
 */
public final class PickedFiles extends ContentProvider {
  public static final String AUTHORITY = "dev.apksim.files";
  private static final List<File> FILES = new ArrayList<>();

  static Uri add(File file) {
    synchronized (FILES) {
      FILES.add(file);
      return new Uri.Builder().scheme("content").authority(AUTHORITY).appendPath(String.valueOf(FILES.size() - 1)).appendPath(file.getName()).build();
    }
  }

  private static File file(Uri uri) throws FileNotFoundException {
    synchronized (FILES) {
      try { return FILES.get(Integer.parseInt(uri.getPathSegments().get(0))); }
      catch (RuntimeException e) { throw new FileNotFoundException(uri.toString()); }
    }
  }

  @Override public boolean onCreate() { return true; }

  @Override public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
    File f;
    try { f = file(uri); } catch (FileNotFoundException e) { return null; }
    String[] columns = projection != null ? projection : new String[] {OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
    Object[] row = new Object[columns.length];
    for (int i = 0; i < columns.length; i++) row[i] = switch (columns[i]) {
      case OpenableColumns.DISPLAY_NAME -> f.getName();
      case OpenableColumns.SIZE -> f.length();
      case "mime_type" -> getType(uri);
      default -> null;
    };
    MatrixCursor c = new MatrixCursor(columns, 1);
    c.addRow(row);
    return c;
  }

  @Override public String getType(Uri uri) {
    String type = uri.getLastPathSegment() == null ? null : ExternalStorageProvider.typeOf(uri.getLastPathSegment());
    return type != null ? type : "application/octet-stream";
  }
  @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
    if (!mode.equals("r")) throw new FileNotFoundException("a file of the Mac is only read: " + uri);
    return ParcelFileDescriptor.open(file(uri), ParcelFileDescriptor.MODE_READ_ONLY);
  }
  @Override public Uri insert(Uri uri, ContentValues values) { return null; }
  @Override public int delete(Uri uri, String selection, String[] selectionArgs) { return 0; }
  @Override public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) { return 0; }
}
