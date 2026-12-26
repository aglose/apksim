package com.google.android.clockwork.ambient;

/**
 * Of the watch's shared library {@code clockwork-ambient}, by which a watch face leaves the ambient screen to a processor of
 * its own. A watch without one has no manager, and the face draws by itself. The Watch Face Format's runtime asks, and has
 * stubs of the library in its APK that throw: this class comes before them, as the system's does.
 */
public final class DisplayOffloadManager {
  private DisplayOffloadManager() {}

  public static DisplayOffloadManager instance() {
    return null;
  }
}
