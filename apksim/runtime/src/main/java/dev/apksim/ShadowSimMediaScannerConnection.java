package dev.apksim;

import android.content.Context;
import android.media.MediaScannerConnection;
import android.media.MediaScannerConnection.OnScanCompletedListener;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowMediaScannerConnection;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * The platform's MediaScannerConnection.scanFile, which asks {@link MediaStoreProvider} and calls the listener with the
 * file's Uri. Robolectric's only notes the paths (kept for a test that asks it) and never calls the listener.
 */
@Implements(MediaScannerConnection.class)
public class ShadowSimMediaScannerConnection extends ShadowMediaScannerConnection {
  @Implementation
  protected static void scanFile(Context context, String[] paths, String[] mimeTypes, OnScanCompletedListener callback) {
    ShadowMediaScannerConnection.scanFile(context, paths, mimeTypes, callback);
    if (paths == null) return;
    Shadow.directlyOn(MediaScannerConnection.class, "scanFile", ClassParameter.from(Context.class, context),
        ClassParameter.from(String[].class, paths), ClassParameter.from(String[].class, mimeTypes),
        ClassParameter.from(OnScanCompletedListener.class, callback));
  }
}
