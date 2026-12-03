package dev.apksim.peer;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;

/** Not exported and without grantUriPermissions: another app's query must be refused (SecurityException). */
public class SecretProvider extends ContentProvider {
  @Override
  public boolean onCreate() {
    return true;
  }

  @Override
  public Cursor query(Uri uri, String[] projection, String selection, String[] args, String sort) {
    MatrixCursor c = new MatrixCursor(new String[] {"secret"});
    c.addRow(new Object[] {"leaked"});
    return c;
  }

  @Override
  public String getType(Uri uri) {
    return null;
  }

  @Override
  public Uri insert(Uri uri, ContentValues values) {
    return null;
  }

  @Override
  public int update(Uri uri, ContentValues values, String selection, String[] args) {
    return 0;
  }

  @Override
  public int delete(Uri uri, String selection, String[] args) {
    return 0;
  }
}
