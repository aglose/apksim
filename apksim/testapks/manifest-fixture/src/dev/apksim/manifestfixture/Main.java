package dev.apksim.manifestfixture;

import android.app.Activity;
import android.app.Application;
import android.content.ComponentName;
import android.content.ContentProviderClient;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.ComponentInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Bundle;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/** Says every fact at its first creation; recreated, that it was made through the factory again. */
public class Main extends Activity {
  private static final String PKG = "dev.apksim.manifestfixture";
  private final String injected;
  private int polls;

  public Main(String injected) { this.injected = injected; }

  @Override
  protected void onCreate(Bundle state) {
    super.onCreate(state);
    TextView text = new TextView(this);
    text.setText("manifest fixture");
    setContentView(text);
    if (state != null) {
      Facts.say("recreated", injected + ", made by the factory " + Facts.count("factory.activity") + " times");
      text.postDelayed(this::finishWhenHeard, 100);
      return;
    }
    Facts.say("started", "Main " + injected + " as " + getComponentName().getShortClassName()
        + " for " + getIntent().getComponent().getShortClassName());
    try {
      facts(getPackageManager());
    } catch (PackageManager.NameNotFoundException e) {
      throw new IllegalStateException(e);
    }
    // Not one of the facts: it depends on the device's kind.
    android.util.Log.i("manifestfixture.start", String.valueOf(getIntent().getCategories()));
    startService(new Intent(this, MainService.class));
    sendBroadcast(new Intent(this, MainReceiver.class));
    text.post(this::recreate);
  }

  /** Once the service and the receiver have said theirs (5 s at most), the app is over. */
  private void finishWhenHeard() {
    if ((Facts.count("heard") < 2) && polls++ < 50) {
      getWindow().getDecorView().postDelayed(this::finishWhenHeard, 100);
      return;
    }
    Facts.say("done", true);
    finishAndRemoveTask();
  }

  private void facts(PackageManager pm) throws PackageManager.NameNotFoundException {
    ApplicationInfo own = getApplicationInfo();
    ApplicationInfo asked = pm.getApplicationInfo(PKG, 0);
    Facts.say("process", Application.getProcessName());
    Facts.say("Process.myProcessName", android.os.Process.myProcessName());
    for (android.app.ActivityManager.RunningAppProcessInfo p : getSystemService(android.app.ActivityManager.class).getRunningAppProcesses()) {
      if (p.pid == android.os.Process.myPid()) Facts.say("running process", p.processName);
    }
    Facts.say("own.processName", own.processName);
    Facts.say("asked.processName", asked.processName);
    Facts.say("own.installed", (own.flags & ApplicationInfo.FLAG_INSTALLED) != 0);
    Facts.say("asked.installed", (asked.flags & ApplicationInfo.FLAG_INSTALLED) != 0);
    // The one the system gives a process and the one it answers describe the same installed app.
    List<String> differ = new ArrayList<>();
    if (own.uid != asked.uid) differ.add("uid");
    if (own.flags != asked.flags) differ.add("flags " + Integer.toHexString(own.flags) + "/" + Integer.toHexString(asked.flags));
    if (own.targetSdkVersion != asked.targetSdkVersion) differ.add("targetSdkVersion");
    if (own.minSdkVersion != asked.minSdkVersion) differ.add("minSdkVersion");
    if (own.enabled != asked.enabled) differ.add("enabled");
    differ(differ, "dataDir", own.dataDir, asked.dataDir);
    differ(differ, "deviceProtectedDataDir", own.deviceProtectedDataDir, asked.deviceProtectedDataDir);
    differ(differ, "sourceDir", own.sourceDir, asked.sourceDir);
    differ(differ, "publicSourceDir", own.publicSourceDir, asked.publicSourceDir);
    differ(differ, "nativeLibraryDir", own.nativeLibraryDir, asked.nativeLibraryDir);
    differ(differ, "taskAffinity", own.taskAffinity, asked.taskAffinity);
    differ(differ, "className", own.className, asked.className);
    differ(differ, "appComponentFactory", own.appComponentFactory, asked.appComponentFactory);
    Facts.say("own and asked differ in", differ);
    Facts.say("metaData", pm.getApplicationInfo(PKG, PackageManager.GET_META_DATA).metaData.get(PKG + ".flag"));

    PackageInfo pi = pm.getPackageInfo(PKG, PackageManager.GET_ACTIVITIES | PackageManager.GET_SERVICES
        | PackageManager.GET_RECEIVERS | PackageManager.GET_PROVIDERS);
    for (ComponentInfo[] infos : new ComponentInfo[][] {pi.activities, pi.services, pi.receivers, pi.providers}) {
      for (ComponentInfo i : infos) Facts.say("of " + i.name.substring(PKG.length() + 1), i.processName);
    }

    for (String authority : new String[] {"one", "two", "other"}) {
      ProviderInfo p = pm.resolveContentProvider(PKG + "." + authority, 0);
      Facts.say("authority " + authority, p == null ? null : p.name.substring(PKG.length() + 1));
    }
    ContentProviderClient client = getContentResolver().acquireContentProviderClient(PKG + ".two");
    Facts.say("two answers", client == null ? null : getContentResolver().getType(Uri.parse("content://" + PKG + ".two/x")));
    if (client != null) client.close();
    Facts.say("one answers", getContentResolver().getType(Uri.parse("content://" + PKG + ".one/x")));
    Facts.say("providers made", Facts.count("TwoNames") + " own, " + Facts.count("OtherProvider") + " of :other");

    ActivityInfo alias = pm.getActivityInfo(new ComponentName(PKG, PKG + ".Alias"), PackageManager.GET_META_DATA);
    Facts.say("alias", alias.name.substring(PKG.length()) + " -> " + alias.targetActivity.substring(PKG.length())
        + ", meta-data " + (alias.metaData == null ? null : alias.metaData.get(PKG + ".alias")));
    // The back-callback flags (hidden API: apksim's android-all has them, the device's SDK does not name them).
    Facts.say("backInvoked.application", backInvoked(pm.getApplicationInfo(PKG, 0)));
    for (String c : new String[] {"LowLauncher", "Main", "Alias", "OtherActivity", "ResourceBack"}) {
      Facts.say("backInvoked." + c, backInvoked(pm.getActivityInfo(new ComponentName(PKG, PKG + "." + c), 0)));
    }
    // The same bool the resource-valued flag names, as this app's configuration resolves it.
    int back = getResources().getIdentifier("back_opt", "bool", PKG);
    Facts.say("resource bool", back == 0 ? "missing" : getResources().getBoolean(back));
    Intent launch = pm.getLaunchIntentForPackage(PKG);
    Facts.say("launch intent", launch == null ? null : launch.getComponent().getShortClassName());
    StringBuilder order = new StringBuilder();
    for (ResolveInfo r : pm.queryIntentActivities(
        new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(PKG), 0)) {
      order.append(r.activityInfo.name.substring(PKG.length())).append(' ').append(r.priority).append("; ");
    }
    Facts.say("launchers", order.toString().trim());
    Facts.say("factory", "application " + Facts.count("factory.application") + ", provider " + Facts.count("factory.provider")
        + ", activity " + Facts.count("factory.activity"));
    properties(pm);
  }

  /** isOnBackInvokedCallbackEnabled of an ApplicationInfo or an ActivityInfo, through reflection. */
  private static boolean backInvoked(Object info) {
    try {
      return (Boolean) info.getClass().getMethod("isOnBackInvokedCallbackEnabled").invoke(info);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e);
    }
  }

  private static void properties(PackageManager pm) throws PackageManager.NameNotFoundException {
    PackageManager.Property p = pm.getProperty(PKG + ".where", PKG);
    Facts.say("property", p.getName().substring(PKG.length()) + " " + p.getString() + " of " + p.getPackageName() + " " + p.getClassName());
    p = pm.getProperty(PKG + ".boolean", PKG);
    Facts.say("property boolean", p.isBoolean() + " " + p.getBoolean());
    p = pm.getProperty(PKG + ".integer", PKG);
    Facts.say("property integer", p.isInteger() + " " + p.getInteger());
    p = pm.getProperty(PKG + ".float", PKG);
    Facts.say("property float", p.isFloat() + " " + p.getFloat());
    p = pm.getProperty(PKG + ".reference", PKG);
    Facts.say("property reference", p.isString() + " " + (p.getString() != null && !p.getString().isEmpty()));
    p = pm.getProperty(PKG + ".resource", PKG);
    Facts.say("property resource", p.isResourceId() + " " + (p.getResourceId() == android.R.string.ok));
    for (String name : new String[] {"Main", "Alias", "MainService", "LowLauncher"}) {
      Facts.say("property of " + name, where(pm, new ComponentName(PKG, PKG + "." + name)));
    }
    try {
      pm.getProperty(PKG + ".missing", PKG);
      Facts.say("property missing", "found");
    } catch (PackageManager.NameNotFoundException e) {
      Facts.say("property missing", "NameNotFoundException");
    }
    List<String> found = new ArrayList<>();
    for (PackageManager.Property q : pm.queryActivityProperty(PKG + ".where")) found.add(q.getString());
    java.util.Collections.sort(found);
    Facts.say("activity properties", found);
    Facts.say("service properties", pm.queryServiceProperty(PKG + ".where").size());
    Facts.say("receiver properties", pm.queryReceiverProperty(PKG + ".where").size());
    Facts.say("application properties", pm.queryApplicationProperty(PKG + ".where").size());
  }

  /** A component without the property does not answer with its application's. */
  private static String where(PackageManager pm, ComponentName component) {
    try {
      PackageManager.Property p = pm.getProperty(PKG + ".where", component);
      return p.getString() + " of " + p.getClassName().substring(PKG.length());
    } catch (PackageManager.NameNotFoundException e) {
      return "NameNotFoundException";
    }
  }

  private static void differ(List<String> out, String name, String a, String b) {
    if (a == null ? b != null : !a.equals(b)) out.add(name + " " + a + "/" + b);
  }
}
