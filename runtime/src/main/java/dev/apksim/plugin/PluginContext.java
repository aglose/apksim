package dev.apksim.plugin;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import java.util.List;
import java.util.function.Predicate;

/** Registration is synchronous and available only during onInstall. */
public interface PluginContext {
  Application application();

  /** Make a simulated package and its services visible to PackageManager. */
  void addPackage(PackageInfo info, List<ResolveInfo> services);

  /** The matcher also answers service discovery. Only a bind calls the handler. */
  void addBoundService(ComponentName component, Predicate<Intent> matcher, BoundServiceHandler handler);

  /** Engine-backed portable registry with full Parcel, lifecycle, and host support. */
  default PortablePlugin.Registry portable() {
    return new PortableRegistry(this);
  }

  /**
   * Draws the app's tiles and Wear widgets in place of apksim's own renderer. Renderers are asked in the order they were added, those of
   * all the launch's plugins.
   */
  void addTileRenderer(TileRenderer renderer);

  /**
   * Answers the app's starts of an activity that is not its own, with startActivityForResult or without a result. The matcher sees every
   * such start but permission requests and those that a test blocks or stubs, and the first handler that matches has it. A matcher that throws doesn't
   * match. For PackageManager to know the activity, name it in {@link PackageInfo#activities} of a package added.
   */
  void addActivity(Predicate<Intent> matcher, ActivityHandler handler);

  /**
   * Answers the control command {@code plugin ID [ARGS...]}, ID being this plugin's, sent as any other (--control, ctl.py,
   * {@code adb shell apksim plugin ID ...}) or from a test with UiAutomation.executeShellCommand. Once per plugin.
   */
  void addCommand(CommandHandler handler);
}
