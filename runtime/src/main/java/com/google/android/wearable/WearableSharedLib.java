package com.google.android.wearable;

/** apksim's stand-in for the Wear shared library's version entry point, which androidx.wear's SharedLibraryVersion reads (API 25+). */
public final class WearableSharedLib {
  private WearableSharedLib() {}

  /**
   * The capability level this stand-in supports: 1, the shared library with the {@code input} package. The Wear
   * libraries choose by this number which of its classes they call: androidx.wear.input and the older
   * com.google.android.support:wearable {@link com.google.android.wearable.input.WearableInputDevice} from 1, the older
   * one also {@link com.google.android.wearable.input.RotaryEncoderHelper} from 1 and
   * com.google.android.wearable.display.WearableDisplayHelper from 2, which is missing here. A higher number needs the
   * classes it promises: each is a NoClassDefFoundError in an app otherwise.
   */
  public static int version() {
    return 1;
  }
}
