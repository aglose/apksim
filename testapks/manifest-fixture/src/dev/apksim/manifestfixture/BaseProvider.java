package dev.apksim.manifestfixture;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;

abstract class BaseProvider extends ContentProvider {
  @Override public boolean onCreate() {
    Facts.made(getClass().getSimpleName());
    return true;
  }
  @Override public String getType(Uri uri) { return "vnd.fixture/" + getClass().getSimpleName(); }
  @Override public Cursor query(Uri u, String[] p, String s, String[] a, String o) { return null; }
  @Override public Uri insert(Uri uri, ContentValues values) { return null; }
  @Override public int delete(Uri uri, String s, String[] a) { return 0; }
  @Override public int update(Uri uri, ContentValues v, String s, String[] a) { return 0; }
}
