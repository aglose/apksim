package example.app;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;

public final class Notes extends ContentProvider {
  private static Bundle given;

  @Override public Bundle call(String method, String arg, Bundle extras) {
    if (method.equals("again")) { // what the plugin has read its own copy of
      Main.hear("given", given);
      return null;
    }
    extras.setClassLoader(Main.class.getClassLoader());
    Main.hear("provider", extras);
    return given = Main.notes("d");
  }

  @Override public boolean onCreate() { return true; }
  @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) { return null; }
  @Override public String getType(Uri uri) { return null; }
  @Override public Uri insert(Uri uri, ContentValues values) { return null; }
  @Override public int delete(Uri uri, String selection, String[] args) { return 0; }
  @Override public int update(Uri uri, ContentValues values, String selection, String[] args) { return 0; }
}
