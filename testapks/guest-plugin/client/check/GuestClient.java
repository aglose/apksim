package check;

import android.app.Activity;
import android.app.Application;
import android.app.Fragment;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.view.ContextThemeWrapper;
import android.widget.TextView;
import dev.apksim.manifestfixture.Facts;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import example.library.Note;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.ServiceLoader;

/** Asks the service plugin for all it has, with the calls an app would use. Another JAR, which shares no class with it. */
public final class GuestClient implements ApksimPlugin {
  private static boolean installed;

  private static void check(boolean right, String what) {
    if (!right) throw new AssertionError(what);
  }

  /** Starts the service plugin's screen from the app's activity, as a library would, and says what it hears. */
  public static final class Asker extends Fragment {
    private Intent start;

    @Override public void onResume() {
      super.onResume();
      Intent now = start;
      start = null;
      if (now != null) startActivityForResult(now, 1);
    }

    @Override public void onActivityResult(int request, int code, Intent data) {
      System.err.println("guest client: answered " + code + (data == null ? "" : " with " + data.getIntExtra("answer", 0)));
    }
  }

  private static final class Resumed implements Application.ActivityLifecycleCallbacks {
    Activity activity;
    boolean forward;
    @Override public void onActivityResumed(Activity a) {
      activity = a;
      if (!forward || a.getIntent().getData() == null) return;
      forward = false; // this one was started for a result, which the plugin's screen is to give
      a.startActivity(new Intent("example.guest.SCREEN").addFlags(Intent.FLAG_ACTIVITY_FORWARD_RESULT));
      a.finish();
    }
    @Override public void onActivityCreated(Activity a, Bundle state) {}
    @Override public void onActivityStarted(Activity a) {}
    @Override public void onActivityPaused(Activity a) {}
    @Override public void onActivityStopped(Activity a) {}
    @Override public void onActivitySaveInstanceState(Activity a, Bundle state) {}
    @Override public void onActivityDestroyed(Activity a) {}
  }

  @Override public void onInstall(PluginContext context) throws Exception {
    Resumed resumed = new Resumed();
    context.application().registerActivityLifecycleCallbacks(resumed);
    context.addCommand(args -> {
      Asker asker = new Asker();
      asker.start = new Intent(args[0].equals("reply") ? "example.guest.REPLY" : "example.guest.SCREEN");
      if (!args[0].equals("forward")) asker.start.putExtra("note", new Note("from the client"));
      if (args[0].equals("new-task")) asker.start.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
      if (args[0].equals("forward")) {
        resumed.forward = true;
        asker.start = new Intent(Intent.ACTION_VIEW, Uri.parse("pick://date")).setClassName(context.application(), args[1]);
      }
      resumed.activity.getFragmentManager().beginTransaction().add(asker, args[0]).commit();
      return "asked";
    });
    check(!installed, "static state of the test before");
    installed = true;
    try {
      Class.forName("example.guest.Service");
      throw new AssertionError("another plugin's classes are visible");
    } catch (ClassNotFoundException expected) {}
    check("the plugin's".equals(Facts.whose()), "the app's class of the same name");
    Application app = context.application();
    try {
      app.getClassLoader().loadClass("check.GuestClient");
      throw new AssertionError("the app sees a plugin's classes");
    } catch (ClassNotFoundException expected) {}
    PackageManager pm = app.getPackageManager();
    check(pm.getPackageInfo("example.guest", 0).getLongVersionCode() == 7, "version");
    ComponentName name = new ComponentName("example.guest", "example.guest.Greeter");
    check(pm.getPackageInfo("example.guest", PackageManager.GET_SIGNATURES).signatures[0].toByteArray().length == 3, "signature");
    check("example.guest".equals(pm.getActivityInfo(new ComponentName("example.guest", "example.guest.Screen"), 0).packageName), "activity");
    check(pm.getInstalledPackages(0).stream().filter(p -> p.packageName.equals("example.guest")).count() == 1, "one package");
    Intent request = new Intent("example.guest.GREET").setPackage("example.guest");
    check(pm.queryIntentServices(request, 0).size() == 1, "one service for the action");
    shared(context, pm);
    IBinder own = (IBinder) Class.forName("android.os.ServiceManager").getMethod("getService", String.class).invoke(null, "example.guest.own");
    check("example.IOwn".equals(own.getInterfaceDescriptor()), "system service");
    List<IBinder> connected = new ArrayList<>();
    ServiceConnection connection = new ServiceConnection() {
      @Override public void onServiceConnected(ComponentName service, IBinder binder) {
        check(name.equals(service), String.valueOf(service));
        connected.add(binder);
      }
      @Override public void onServiceDisconnected(ComponentName service) {}
    };
    check(app.bindService(request.setComponent(name), Context.BIND_AUTO_CREATE, Runnable::run, connection), "bind");
    Parcel data = Parcel.obtain(), reply = Parcel.obtain();
    check(connected.get(0).transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0), "reply");
    reply.readException();
    String greeting = reply.readString();
    app.unbindService(connection);
    System.err.println("guest client: greeted, " + greeting);
    new Handler(Looper.getMainLooper()).post(() -> {
      app.startActivity(new Intent("example.guest.SCREEN").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      try {
        int code = Context.CONTEXT_INCLUDE_CODE | Context.CONTEXT_IGNORE_SECURITY;
        Context guest = app.createPackageContext("example.guest", code);
        ClassLoader loader = guest.getClassLoader();
        TextView view = (TextView) loader.loadClass("example.guest.Label").getConstructor(Context.class).newInstance(app);
        System.err.println("guest client: " + view.getText());
        Context themed = new ContextThemeWrapper(guest, android.R.style.Theme_Material);
        check(themed.getClassLoader() == loader, "the loader of a themed package context");
        check(themed.createConfigurationContext(app.getResources().getConfiguration()).getClassLoader() == loader, "and of one made from it");
        ClassLoader both = app.createPackageContext("example.shared", code).getClassLoader();
        check(both.loadClass("example.guest.Label") == view.getClass(), "the first plugin's class");
        check(both.loadClass("check.GuestClient") == GuestClient.class, "the second plugin's class");
        check(ServiceLoader.load(both.loadClass("example.library.Voice"), both).iterator().hasNext(), "what the first plugin's JAR lists for ServiceLoader");
        Parcel parcel = Parcel.obtain();
        parcel.writeParcelable(new Note("shared"), 0);
        parcel.setDataPosition(0);
        check(parcel.readParcelable(both).getClass() == both.loadClass("example.library.Note"), "a Parcel read with the loader of both");
        System.err.println("guest client: package contexts passed");
      } catch (ReflectiveOperationException | PackageManager.NameNotFoundException e) {
        System.err.println("guest client: no class from the package, " + e);
      }
    });
  }

  /** A package that the service plugin has added already. */
  private static void shared(PluginContext context, PackageManager pm) throws PackageManager.NameNotFoundException {
    PackageInfo info = new PackageInfo();
    info.packageName = "example.shared";
    info.setLongVersionCode(2);
    ResolveInfo declared = new ResolveInfo();
    declared.serviceInfo = new ServiceInfo();
    declared.serviceInfo.name = "example.shared.Declared";
    declared.serviceInfo.enabled = declared.serviceInfo.exported = true;
    info.requestedPermissions = new String[] {"example.TWO", "example.BOTH"};
    info.requestedPermissionsFlags = new int[] {0, PackageInfo.REQUESTED_PERMISSION_GRANTED, 0};  // one too many
    ResolveInfo picker = new ResolveInfo();
    picker.activityInfo = new ActivityInfo();
    picker.activityInfo.name = "example.shared.Picker";
    picker.activityInfo.enabled = picker.activityInfo.exported = true;
    picker.filter = new IntentFilter("example.shared.PICK");
    picker.filter.addCategory(Intent.CATEGORY_DEFAULT);
    ResolveInfo plain = new ResolveInfo();
    plain.activityInfo = picker.activityInfo;
    plain.filter = new IntentFilter("example.shared.PLAIN");
    ResolveInfo second = new ResolveInfo();
    second.activityInfo = picker.activityInfo;
    second.filter = new IntentFilter(picker.filter);
    second.filter.addAction("example.shared.SECOND");
    ResolveInfo listed = new ResolveInfo();  // not in PackageInfo.activities
    listed.activityInfo = new ActivityInfo();
    listed.activityInfo.name = "example.shared.Listed";
    listed.activityInfo.enabled = listed.activityInfo.exported = true;
    listed.filter = new IntentFilter("example.shared.LISTED");
    ProviderInfo provider = new ProviderInfo();
    provider.name = "example.shared.Provider";
    provider.authority = "example.shared.data";
    provider.enabled = provider.exported = true;
    info.activities = new ActivityInfo[] {picker.activityInfo};
    info.providers = new ProviderInfo[] {provider};
    context.addPackage(info, List.of(declared, picker, plain, second, listed));
    PackageInfo merged = pm.getPackageInfo(info.packageName, PackageManager.GET_SIGNATURES | PackageManager.GET_PERMISSIONS);
    System.err.println("guest client: permissions " + String.join(" ", merged.requestedPermissions) + " " + Arrays.toString(merged.requestedPermissionsFlags));
    check(merged.getLongVersionCode() == 2 && merged.signatures.length == 1, "a package of two plugins");
    Intent named = new Intent().setClassName(info.packageName, declared.serviceInfo.name);
    check(pm.resolveService(named, 0) != null, "a service that is only declared");
    for (String owner : new String[] {null, info.packageName}) {
      ResolveInfo found = pm.resolveActivity(new Intent("example.shared.PICK").setPackage(owner), PackageManager.MATCH_DEFAULT_ONLY);
      check(found != null && picker.activityInfo.name.equals(found.activityInfo.name), "the activity that answers an action, asked of " + owner);
    }
    check(pm.queryIntentActivities(new Intent("example.shared.PICK"), 0).size() == 1, "an activity once when two of its filters match");
    check(pm.resolveActivity(new Intent("example.shared.SECOND"), 0) != null, "an activity by its second filter");
    Intent component = new Intent().setClassName(info.packageName, listed.activityInfo.name);
    check(pm.resolveActivity(component, 0) != null && pm.getActivityInfo(component.getComponent(), 0) != null, "an activity of the list by its name");
    check(pm.getPackageInfo(info.packageName, PackageManager.GET_ACTIVITIES).activities.length == 2, "and among the package's activities");
    check(pm.resolveActivity(new Intent("example.shared.PICK").setPackage("example.guest"), 0) == null, "no activity of another package");
    Intent unlisted = new Intent("example.shared.PLAIN");
    check(pm.resolveActivity(unlisted, 0) != null, "an activity without the default category");
    check(pm.resolveActivity(unlisted, PackageManager.MATCH_DEFAULT_ONLY) == null, "and not for who wants only those with it");
    check(pm.resolveActivity(new Intent("example.shared.OTHER"), 0) == null, "no activity for another action");
    check(pm.resolveContentProvider("example.shared.data", 0) != null, "a provider by its authority");
    check(context.application().getContentResolver().acquireUnstableContentProviderClient("example.shared.data") == null, "no provider behind it");
  }

  @Override public void close() {
    System.err.println("guest client closed");
  }
}
