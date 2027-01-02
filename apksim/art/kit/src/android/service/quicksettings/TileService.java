package android.service.quicksettings;

import android.app.Dialog;
import android.app.PendingIntent;
import android.app.Service;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;

/** An app's quick settings tile. The system binds it once its user has added the tile, which nobody has here. */
public class TileService extends Service {
  public static final String ACTION_QS_TILE = "android.service.quicksettings.action.QS_TILE",
      ACTION_QS_TILE_PREFERENCES = "android.service.quicksettings.action.QS_TILE_PREFERENCES",
      CATEGORY_ACCESSIBILITY = "android.service.quicksettings.CATEGORY_ACCESSIBILITY",
      CATEGORY_CONNECTIVITY = "android.service.quicksettings.CATEGORY_CONNECTIVITY",
      CATEGORY_DISPLAY = "android.service.quicksettings.CATEGORY_DISPLAY",
      CATEGORY_PRIVACY = "android.service.quicksettings.CATEGORY_PRIVACY",
      CATEGORY_UTILITIES = "android.service.quicksettings.CATEGORY_UTILITIES",
      META_DATA_ACTIVE_TILE = "android.service.quicksettings.ACTIVE_TILE",
      META_DATA_TILE_CATEGORY = "android.service.quicksettings.TILE_CATEGORY",
      META_DATA_TOGGLEABLE_TILE = "android.service.quicksettings.TOGGLEABLE_TILE";
  private final Tile tile = new Tile();
  @Override public void onDestroy() { super.onDestroy(); }
  public void onTileAdded() {}
  public void onTileRemoved() {}
  public void onStartListening() {}
  public void onStopListening() {}
  public void onClick() {}
  public final void showDialog(Dialog dialog) { throw new UnsupportedOperationException("TileService.showDialog without a panel"); }
  public final void unlockAndRun(Runnable task) { task.run(); }
  public final boolean isSecure() { return false; }
  public final boolean isLocked() { return false; }
  public final void startActivityAndCollapse(Intent intent) {
    if (getApplicationInfo().targetSdkVersion >= 34) throw new UnsupportedOperationException("startActivityAndCollapse: Starting activity from TileService using an Intent is not allowed.");
    startActivity(intent);
  }
  public final void startActivityAndCollapse(PendingIntent intent) {
    if (intent == null) throw new NullPointerException();
    try { intent.send(); } catch (PendingIntent.CanceledException e) { throw new IllegalStateException(e); }
  }
  public final Tile getQsTile() { return tile; }
  @Override public IBinder onBind(Intent intent) { return new Binder(); }
  public static final void requestListeningState(Context context, ComponentName component) {
    if (!context.getPackageName().equals(component.getPackageName())) throw new SecurityException("Invalid component " + component);
  } // asks for a tile that has been added to be refreshed
}
