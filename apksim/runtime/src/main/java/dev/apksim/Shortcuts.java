package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.content.res.XmlResourceParser;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import android.provider.Settings;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import org.robolectric.shadows.ShadowShortcutManager;
import org.robolectric.util.ReflectionHelpers;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/**
 * The app's shortcuts as a launcher shows them ({@link PhoneHome}): those of its manifest ({@code android.app.shortcuts}
 * meta-data), which Robolectric's ShortcutManager does not read, and those it published or pinned there.
 */
final class Shortcuts {
  /** What fits in the list over an icon, and how many of them are dynamic ones where there are more: as in Launcher3. */
  private static final int SHOWN = 4, SHOWN_DYNAMIC = 2;

  private Shortcuts() {}

  private static ShortcutManager manager(Application app) {
    return app.getSystemService(ShortcutManager.class);
  }

  /** The launcher activity a shortcut is under: the first one, if it names none. */
  private static ComponentName under(Application app, ShortcutInfo s) {
    if (s.getActivity() != null) return s.getActivity();
    List<ResolveInfo> all = SystemHome.launchable(app);
    return all.isEmpty() ? null : SystemHome.name(all.get(0));
  }

  /** All of ACTIVITY's: the manifest's, then the published ones, each by rank. */
  static List<ShortcutInfo> of(Application app, ComponentName activity) {
    List<ShortcutInfo> out = new ArrayList<>(manifest(app, activity));
    List<ShortcutInfo> dynamic = new ArrayList<>();
    for (ShortcutInfo s : manager(app).getDynamicShortcuts()) if (activity.equals(under(app, s))) dynamic.add(s);
    dynamic.sort(Comparator.comparingInt(ShortcutInfo::getRank).thenComparingInt(ShadowSimShortcutManager::place));
    out.addAll(dynamic);
    return out;
  }

  /** Those a long press on ACTIVITY's icon shows. */
  static List<ShortcutInfo> shown(Application app, ComponentName activity) {
    List<ShortcutInfo> all = of(app, activity);
    int fixed = manifest(app, activity).size(), dynamic = all.size() - fixed;
    int first = Math.min(fixed, SHOWN - Math.min(dynamic, SHOWN_DYNAMIC));
    List<ShortcutInfo> out = new ArrayList<>(all.subList(0, first));
    out.addAll(all.subList(fixed, fixed + Math.min(dynamic, SHOWN - first)));
    return out;
  }

  /** Those the user has on the home screen. One pinned by its id alone has the name, icon and intent it was published with. */
  static List<ShortcutInfo> pinned(Application app) {
    List<ShortcutInfo> out = new ArrayList<>();
    for (ShortcutInfo s : manager(app).getPinnedShortcuts()) {
      ShortcutInfo published = s.getIntent() == null || s.getShortLabel() == null ? published(app, s.getId()) : null;
      out.add(published == null ? s : published);
    }
    return out;
  }

  private static ShortcutInfo published(Application app, String id) {
    for (ResolveInfo r : SystemHome.launchable(app)) {
      for (ShortcutInfo s : of(app, SystemHome.name(r))) if (s.getId().equals(id)) return s;
    }
    return null;
  }

  static ShortcutInfo find(Application app, String id) {
    ShortcutInfo s = published(app, id);
    if (s != null) return s;
    for (ShortcutInfo p : pinned(app)) if (p.getId().equals(id)) return p;
    return null;
  }

  /** False once the app has disabled it: Robolectric notes that beside the ShortcutInfo, which goes on saying that it is enabled. */
  static boolean enabled(ShortcutInfo s) {
    Map<String, ShortcutInfo> disabled = ReflectionHelpers.getStaticField(ShadowShortcutManager.class, "disabledPinnedShortcuts");
    return s.isEnabled() && !disabled.containsKey(s.getId());
  }

  static CharSequence label(Application app, ShortcutInfo s) {
    if (s.getShortLabel() != null) return s.getShortLabel();
    if (s.getShortLabelResourceId() != 0) return app.getText(s.getShortLabelResourceId());
    return s.getId();
  }

  /** Its icon; without one null, or the app's for a PINNED one, as a device has it. */
  static Drawable icon(Application app, ShortcutInfo s, boolean pinned) {
    try {
      Icon icon = s.getIcon();
      if (icon == null && pinned && app.getApplicationInfo().icon != 0) icon = Icon.createWithResource(app, app.getApplicationInfo().icon);
      return icon == null ? null : icon.loadDrawable(app);
    } catch (RuntimeException e) {
      return null;  // one the framework cannot load here: the name is enough
    }
  }

  /**
   * As LauncherApps.startShortcut: ID as the app has it now, which may not be what the screen still shows, with all of its
   * intents, the last on top. Returns why it did not start, or null.
   */
  static String start(Application app, String id) {
    ShortcutInfo s = find(app, id);
    if (s == null) return "the shortcut " + id + " is no longer there";
    if (!enabled(s)) return "the shortcut " + s.getId() + " is disabled";
    Intent[] intents = s.getIntents();
    if (intents == null || intents.length == 0) return "the shortcut " + s.getId() + " has no intent";
    for (Intent intent : intents) {
      if (opens(app, intent)) continue;
      ComponentName named = intent.getComponent();
      return "the shortcut " + s.getId() + (named != null ? " names no activity there is: " + named.flattenToShortString() : " has an intent nothing opens: " + intent);
    }
    intents[0].addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    app.startActivities(intents);
    return null;
  }

  /** Whether Host has something to do for INTENT: all of them are asked before the first starts, as half a stack helps nobody. */
  private static boolean opens(Application app, Intent intent) {
    ComponentName named = intent.getComponent();
    if (named != null) {
      return intent.resolveActivityInfo(app.getPackageManager(), 0) != null
          || !named.getPackageName().equals(app.getPackageName()) && SystemLink.startable(named);
    }
    if (app.getPackageManager().resolveActivity(intent, 0) != null || SystemLink.resolve(intent) != null) return true;
    if (intent.getPackage() != null) return false;
    String action = intent.getAction();
    // What Host answers without an activity: the Mac's (DeviceControls.openOnHost) and the note about Settings.
    if (Intent.ACTION_CHOOSER.equals(action) || Intent.ACTION_SEND.equals(action) || Settings.ACTION_SETTINGS.equals(action)) return true;
    String scheme = !Intent.ACTION_VIEW.equals(action) || intent.getData() == null ? null : intent.getData().getScheme();
    // (A web link has no stand-in for a browser when the app's <queries> name none, and opens all the same.)
    return "mailto".equalsIgnoreCase(scheme) || "http".equalsIgnoreCase(scheme) || "https".equalsIgnoreCase(scheme);
  }

  /** ACTIVITY's enabled shortcuts in the manifest, as ShortcutParser reads them. */
  private static List<ShortcutInfo> manifest(Application app, ComponentName activity) {
    List<ShortcutInfo> out = new ArrayList<>();
    int xml;
    try {
      ActivityInfo info = app.getPackageManager().getActivityInfo(activity, PackageManager.GET_META_DATA);
      xml = info.metaData == null ? 0 : info.metaData.getInt("android.app.shortcuts");
    } catch (PackageManager.NameNotFoundException e) {
      return out;
    }
    if (xml == 0) return out;
    Resources res = app.getResources();
    try (XmlResourceParser p = res.getXml(xml)) {
      ShortcutInfo.Builder now = null;
      List<Intent> intents = new ArrayList<>();
      for (int event; (event = p.next()) != XmlPullParser.END_DOCUMENT; ) {
        boolean shortcut = "shortcut".equals(p.getName()) && p.getDepth() == 2;
        if (event == XmlPullParser.START_TAG && shortcut) {
          intents.clear();
          now = shortcut(app, res.obtainAttributes(p, com.android.internal.R.styleable.Shortcut), activity, out.size());
        } else if (event == XmlPullParser.START_TAG && now != null && "intent".equals(p.getName()) && p.getDepth() == 3) {
          Intent intent = Intent.parseIntent(res, p, p);
          if (intent.getAction() != null) intents.add(intent);
        } else if (event == XmlPullParser.END_TAG && shortcut) {
          if (now != null && !intents.isEmpty()) {
            intents.get(0).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK | Intent.FLAG_ACTIVITY_TASK_ON_HOME);
            out.add(now.setIntents(intents.toArray(new Intent[0])).build());
          }
          now = null;
        }
      }
    } catch (XmlPullParserException | IOException | RuntimeException e) {
      System.err.println("[apksim] launcher: the shortcuts of " + activity.flattenToShortString() + " could not be read: " + e);
    }
    return out;
  }

  /** The shortcut an element describes, without its intents; null for a disabled one, or one that lacks what it needs. */
  private static ShortcutInfo.Builder shortcut(Application app, TypedArray a, ComponentName activity, int rank) {
    try {
      String id = a.getString(com.android.internal.R.styleable.Shortcut_shortcutId);
      CharSequence label = a.getText(com.android.internal.R.styleable.Shortcut_shortcutShortLabel);
      CharSequence longer = a.getText(com.android.internal.R.styleable.Shortcut_shortcutLongLabel);
      int icon = a.getResourceId(com.android.internal.R.styleable.Shortcut_icon, 0);
      if (!a.getBoolean(com.android.internal.R.styleable.Shortcut_enabled, true) || id == null || label == null) return null;
      ShortcutInfo.Builder b = new ShortcutInfo.Builder(app, id).setActivity(activity).setShortLabel(label).setRank(rank);
      if (longer != null) b.setLongLabel(longer);
      if (icon != 0) b.setIcon(Icon.createWithResource(app, icon));
      return b;
    } finally {
      a.recycle();
    }
  }
}
