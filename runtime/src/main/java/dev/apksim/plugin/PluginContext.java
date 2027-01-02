package dev.apksim.plugin;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.ResolveInfo;
import android.os.IBinder;
import java.util.List;
import java.util.function.Function;
import java.util.function.Predicate;

/** Registration is synchronous and available only during onInstall. */
public interface PluginContext {
  Application application();

  /** Optional ART extension. Built-in commands take precedence. The handler receives the argument string. */
  default void addControlCommand(String verb, java.util.function.Function<String, String> handler) {
    throw new UnsupportedOperationException("custom control commands");
  }

  record ActivityReply(int code, Intent data) {}

  /** Optional ART extension. Answer an unresolved external startActivityForResult. Return null to decline. */
  default void addActivityResultHandler(java.util.function.Function<Intent, ActivityReply> handler) {
    throw new UnsupportedOperationException("external activity results");
  }

  /**
   * Make a simulated package and its components visible to PackageManager. {@code components} are its services, and those of its activities
   * that are to be found by what they answer: each such {@link ResolveInfo} has an activityInfo and, as its filter, an IntentFilter.
   * Activities in {@link PackageInfo#activities} alone are found by their names. A component without a packageName is of INFO's package.
   */
  void addPackage(PackageInfo info, List<ResolveInfo> components);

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

  /**
   * The binder of the system service NAME, in place of apksim's own if there is one: "credential" for Credential Manager, say. NAME is what the
   * framework asks ServiceManager for, which isn't always the name for {@code Context.getSystemService}: StorageManager's is "mount". The manager
   * then calls it, unless a stand-in of apksim's or Robolectric's answers for the manager itself. Each name has one plugin, and "healthconnect" and
   * "webviewupdate" none. Whoever asked before onInstall, as in attachBaseContext, keeps what they got, and so do
   * NotificationManager and AudioManager from one test to the next: a plugin for "notification" or "audio" needs lasting=true.
   * With {@code --engine art} only code that asks ServiceManager itself gets it, as the managers there call no service.
   */
  void addSystemService(String name, IBinder service);

  /**
   * The manager TYPE of the Wear SDK's, one that apksim lacks: {@code Sdk.getWearManager(context, TYPE)} gives the app what MANAGER makes of its
   * context, each time it asks. On a watch only, and apksim's own managers come first. The app names TYPE, so its package is one that
   * the descriptor's {@code shares} names. Each type has one plugin.
   */
  default <T> void addWearManager(Class<T> type, Function<Context, T> manager) {
    throw new UnsupportedOperationException("a Wear SDK manager");
  }

  /**
   * Runs a control command, {@code command("watchface", "show", path)} say, and returns its answer. On the main thread only, and also after
   * onInstall. IllegalStateException for a command that fails, for any before the app takes commands, which is some time after onInstall,
   * and in a test run for one that the test's shell doesn't have.
   */
  default String command(String... args) {
    throw new UnsupportedOperationException("control commands");
  }

  /** Optional ART host for a plugin that renders a Watch Face Format resource package. */
  default void addWatchFaceRenderer(WatchFaceRenderer renderer) {
    throw new UnsupportedOperationException("watch face renderer");
  }
}
