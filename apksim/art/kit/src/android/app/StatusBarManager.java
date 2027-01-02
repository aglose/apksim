package android.app;

import android.content.ComponentName;
import android.graphics.drawable.Icon;
import java.util.Objects;
import java.util.concurrent.Executor;
import java.util.function.Consumer;

/** This device draws no status bar with tiles, and says so. */
public class StatusBarManager {
  public static final int SHOW_POWER_MENU_RESULT_DISABLED = 1, SHOW_POWER_MENU_RESULT_SHOWING = 0,
      SHOW_POWER_MENU_RESULT_UNKNOWN = -1, TILE_ADD_REQUEST_ERROR_APP_NOT_IN_FOREGROUND = 1004,
      TILE_ADD_REQUEST_ERROR_BAD_COMPONENT = 1002, TILE_ADD_REQUEST_ERROR_MISMATCHED_PACKAGE = 1000,
      TILE_ADD_REQUEST_ERROR_NOT_CURRENT_USER = 1003, TILE_ADD_REQUEST_ERROR_NO_STATUS_BAR_SERVICE = 1005,
      TILE_ADD_REQUEST_ERROR_REQUEST_IN_PROGRESS = 1001, TILE_ADD_REQUEST_RESULT_TILE_ADDED = 2,
      TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED = 1, TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED = 0;
  StatusBarManager() {}
  public void requestAddTileService(ComponentName tile, CharSequence label, Icon icon, Executor executor, Consumer<Integer> result) {
    Objects.requireNonNull(tile);
    Objects.requireNonNull(label);
    Objects.requireNonNull(icon);
    Objects.requireNonNull(executor);
    Objects.requireNonNull(result);
    executor.execute(() -> result.accept(TILE_ADD_REQUEST_ERROR_NO_STATUS_BAR_SERVICE));
  }
  public boolean canLaunchCaptureContentActivityForNote(Activity activity) { return false; }
}
