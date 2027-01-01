package dev.apksim.plugin;

import android.content.Context;
import android.view.View;
import java.io.IOException;

/** Optional ART renderer for Watch Face Format APKs. Return null to let another renderer try. */
@FunctionalInterface
public interface WatchFaceRenderer {
  Face open(Context context, Resources resources) throws Exception;

  /** Read a resource such as res/raw/watchface.xml from the selected APK during open. */
  interface Resources {
    byte[] read(String entry) throws IOException;
  }

  interface Face extends AutoCloseable {
    View view();
    default void ambient(boolean enabled) throws Exception {}
    default void refresh() throws Exception {}
    default String status() { return "shown"; }
    @Override default void close() throws Exception {}
  }
}
