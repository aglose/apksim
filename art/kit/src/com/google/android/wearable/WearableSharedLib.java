package com.google.android.wearable;

/** apksim's stand-in for the Wear shared library's version entry point, which androidx.wear's SharedLibraryVersion reads (API 25+). */
public final class WearableSharedLib {
  private WearableSharedLib() {}

  public static int version() {
    return 1;
  }
}
