package check;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.os.Parcel;
import android.provider.Settings;
import dev.apksim.plugin.ActivityHandler;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import dev.apksim.resultfixture.Ticket;
import java.util.Base64;
import java.util.List;

/** Stands in for the activity that testapks/result-fixture's Outside starts. */
public final class Screens implements ApksimPlugin {
  private ActivityHandler.Result never;

  @Override public void onInstall(PluginContext context) {
    PackageInfo info = new PackageInfo();
    info.packageName = "check.screens";
    info.applicationInfo = new ApplicationInfo();
    info.applicationInfo.packageName = info.packageName;
    ActivityInfo screen = new ActivityInfo();
    screen.packageName = info.packageName;
    screen.name = "check.screens.Screen";
    screen.applicationInfo = info.applicationInfo;
    context.addPackage(info, List.of());
    info = new PackageInfo();  // the same package from someone who knows its screen
    info.packageName = "check.screens";
    info.applicationInfo = screen.applicationInfo;
    info.activities = new ActivityInfo[] {screen};
    context.addPackage(info, List.of());
    var known = new Intent().setComponent(new ComponentName(info.packageName, screen.name));
    if (context.application().getPackageManager().resolveActivity(known, 0) == null) throw new AssertionError("unknown activity");

    // The app's activity that hands on, as `system deliver` takes it.
    Parcel parcel = Parcel.obtain();
    new Intent().setClassName(context.application(), "dev.apksim.resultfixture.Client$Forward").writeToParcel(parcel, 0);
    System.err.println("forward intent " + Base64.getEncoder().encodeToString(parcel.marshall()));
    parcel.recycle();

    // Throws, as these starts have no data, and the next one is asked.
    context.addActivity(intent -> intent.getData().getHost().equals("pay"), (from, intent, result) -> {
      throw new AssertionError("asked for a start without data: " + intent);
    });
    // The ticket is of this JAR's class, for the matcher too.
    context.addActivity(intent -> "check.SCREEN".equals(intent.getAction())
        && (!intent.hasExtra("ticket") || intent.getParcelableExtra("ticket", Ticket.class).text.equals("there")), this::start);
    context.addActivity(intent -> Settings.ACTION_WIFI_SETTINGS.equals(intent.getAction()), this::start);
    context.addActivity(intent -> true, (from, intent, result) -> {
      throw new AssertionError("asked although another has it: " + intent);
    });
  }

  private void start(Activity from, Intent intent, ActivityHandler.Result result) {
    System.err.println("screen asked from " + (from == null ? null : from.getClass().getSimpleName()));
    if (intent.hasExtra("throw")) throw new NoClassDefFoundError("on purpose");
    if (from != null && from.isDestroyed()) throw new AssertionError("recreated since: " + from);
    if (intent.hasExtra("never")) {
      never = result;
      return;
    }
    Intent answer = new Intent(intent.hasExtra("row") ? "answer " + intent.getIntExtra("row", 0) : "answer");
    if (intent.hasExtra("ticket")) {
      answer.putExtra("ticket", new Ticket(intent.getParcelableExtra("ticket", Ticket.class).text + " and back"));
    }
    if (intent.hasExtra("later")) {
      new Thread(() -> {
        try {
          Thread.sleep(intent.getIntExtra("later", 0));
        } catch (InterruptedException e) {
          return;
        }
        result.set(Activity.RESULT_OK, answer);
      }).start();
      return;
    }
    result.set(Activity.RESULT_OK, answer);
    result.set(Activity.RESULT_CANCELED, null);  // the first counts
  }

  /** Too late: the activity must hear nothing, in the next test either. */
  @Override public void close() {
    if (never != null) never.set(Activity.RESULT_OK, new Intent("late"));
  }
}
