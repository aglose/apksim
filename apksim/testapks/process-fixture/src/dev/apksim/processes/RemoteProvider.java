package dev.apksim.processes;

import android.content.ContentValues;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;

public class RemoteProvider extends App.Facts {
  static volatile String stopped = "not asked";

  @Override public Uri insert(Uri uri, ContentValues values, Bundle extras) {
    return extras == null ? null : Uri.withAppendedPath(uri, extras.getString("suffix"));
  }

  @Override public int update(Uri uri, ContentValues values, Bundle extras) { return extras.getInt("update"); }

  @Override public int delete(Uri uri, Bundle extras) { return extras.getInt("delete"); }

  @Override
  public boolean onCreate() {
    stopped = String.valueOf(getContext().stopService(new Intent(getContext(), LocalService.class)));
    if (getContext().getFileStreamPath("early").delete()) {
      App.channel(getContext(), "theirs");
      android.os.SystemClock.sleep(2000);  // the default process has it before it can call this one
    }
    return true;
  }
}
