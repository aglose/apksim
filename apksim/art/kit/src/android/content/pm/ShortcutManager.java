package android.content.pm;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.res.Resources;
import android.content.res.XmlResourceParser;
import android.util.ArraySet;
import android.util.Log;
import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** The app's shortcuts for this launch. A simulated launcher accepts pin requests without showing a home screen. */
public class ShortcutManager {
  public static final int FLAG_MATCH_CACHED = 8, FLAG_MATCH_DYNAMIC = 2, FLAG_MATCH_MANIFEST = 1,
      FLAG_MATCH_PINNED = 4;
  private static final int MAX = 15, ICON = 192;
  private static final String TAG = "ShortcutService", ANDROID = "http://schemas.android.com/apk/res/android";
  private final Context context;
  private boolean read;
  private final Map<String, ShortcutInfo> all = new LinkedHashMap<>();

  public ShortcutManager(Context context) { this.context = context; }

  /** Those that the launcher activities' android.app.shortcuts files declare, in that order. */
  private void declared() {
    if (read) return;
    read = true;
    PackageManager packages = context.getPackageManager();
    Intent intent = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(context.getPackageName());
    for (ResolveInfo each : packages.queryIntentActivities(intent, PackageManager.GET_META_DATA)) {
      int file = each.activityInfo.metaData == null ? 0 : each.activityInfo.metaData.getInt("android.app.shortcuts");
      if (file == 0) continue;
      try (XmlResourceParser xml = context.getResources().getXml(file)) {
        read(xml, new ComponentName(context.getPackageName(), each.activityInfo.name));
      } catch (XmlPullParserException | IOException e) { Log.w(TAG, "Failed to read the shortcuts of " + each.activityInfo.name, e); }
    }
  }

  private void read(XmlResourceParser xml, ComponentName activity) throws XmlPullParserException, IOException {
    Resources res = context.getResources();
    ShortcutInfo now = null;
    List<Intent> intents = new ArrayList<>();
    boolean usable = false;
    int rank = 0;
    for (int event; (event = xml.next()) != XmlPullParser.END_DOCUMENT; ) {
      String tag = xml.getName();
      if (event == XmlPullParser.END_TAG && tag.equals("shortcut") && now != null) {
        // A disabled one lives on only where it was pinned.
        if (usable && intents.isEmpty()) Log.e(TAG, "Shortcut " + now.id + " has no intent. Skipping it.");
        else if (usable) {
          intents.get(0).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK | Intent.FLAG_ACTIVITY_TASK_ON_HOME);
          now.intents = intents.toArray(new Intent[0]);
          now.rank = rank++;
          all.put(now.id, now);
        }
        now = null;
      }
      if (event != XmlPullParser.START_TAG) continue;
      if (tag.equals("shortcut")) {
        String id = xml.getAttributeValue(ANDROID, "shortcutId");
        int label = xml.getAttributeResourceValue(ANDROID, "shortcutShortLabel", 0), more = xml.getAttributeResourceValue(ANDROID, "shortcutLongLabel", 0);
        intents.clear();
        usable = false;
        if (id == null || id.isEmpty() || label == 0) { Log.e(TAG, "A shortcut without " + (label == 0 ? "a shortcutShortLabel resource" : "a shortcutId") + ". Skipping it."); continue; }
        now = new ShortcutInfo(id, context.getPackageName());
        now.activity = activity;
        now.label = res.getString(label);
        now.longLabel = more == 0 ? null : res.getString(more);
        int why = xml.getAttributeResourceValue(ANDROID, "shortcutDisabledMessage", 0);
        now.disabled = why == 0 ? null : res.getString(why);
        now.flags = ShortcutInfo.MANIFEST;
        now.changed = System.currentTimeMillis();
        int on = xml.getAttributeResourceValue(ANDROID, "enabled", 0);
        usable = on != 0 ? res.getBoolean(on) : xml.getAttributeBooleanValue(ANDROID, "enabled", true);
      } else if (now != null && tag.equals("intent")) {
        Intent to = Intent.parseIntent(res, xml, xml);
        if (to.getAction() == null) { Log.e(TAG, "Shortcut intent must have an action. Skipping " + now.id + "."); usable = false; }
        intents.add(to);
      } else if (now != null && tag.equals("categories")) {
        if (now.categories == null) now.categories = new ArraySet<>();
        now.categories.add(xml.getAttributeValue(ANDROID, "name"));
      }
    }
  }

  private void changeable(List<String> ids) {
    declared();
    for (String id : ids) if (all.containsKey(id) && all.get(id).isImmutable()) throw new IllegalArgumentException("Manifest shortcut ID=" + id + " may not be manipulated via APIs");
  }
  private void changeable(String id) { changeable(List.of(id)); }

  private ComponentName main() {
    Intent intent = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(context.getPackageName());
    List<ResolveInfo> found = context.getPackageManager().queryIntentActivities(intent, 0);
    return found.isEmpty() ? null : new ComponentName(context.getPackageName(), found.get(0).activityInfo.name);
  }

  private List<ShortcutInfo> with(int flags) {
    List<ShortcutInfo> found = new ArrayList<>();
    for (ShortcutInfo s : all.values()) if ((s.flags & flags) != 0) found.add(s.copy());
    return found;
  }

  private int room(ComponentName activity) {
    int used = 0;
    for (ShortcutInfo s : all.values())
      if ((s.isDynamic() || s.isDeclaredInManifest()) && activity != null && activity.equals(s.activity)) used++;
    return MAX - used;
  }

  private void put(ShortcutInfo given) {
    changeable(given.id);
    ShortcutInfo s = given.copy();
    s.icon = given.icon;
    s.flags = given.flags & ShortcutInfo.LONG_LIVED | ShortcutInfo.DYNAMIC;
    s.complete(main());
    ShortcutInfo old = all.get(s.id);
    if (old != null && old.isPinned()) s.flags |= ShortcutInfo.PINNED;
    if ((old == null || !old.isDynamic()) && room(s.activity) <= 0) throw new IllegalArgumentException("Max number of dynamic shortcuts exceeded");
    all.put(s.id, s);
  }

  public synchronized boolean setDynamicShortcuts(List<ShortcutInfo> list) {
    for (ShortcutInfo s : list) { changeable(s.id); s.copy().complete(main()); }
    if (list.size() > MAX) throw new IllegalArgumentException("Max number of dynamic shortcuts exceeded");
    removeAllDynamicShortcuts();
    for (ShortcutInfo s : list) put(s);
    return true;
  }
  public synchronized boolean addDynamicShortcuts(List<ShortcutInfo> list) {
    for (ShortcutInfo s : list) put(s);
    return true;
  }
  public synchronized void pushDynamicShortcut(ShortcutInfo s) {
    if (s == null) throw new NullPointerException("shortcut cannot be null");
    changeable(s.id);
    ComponentName activity = s.activity == null ? main() : s.activity;
    ShortcutInfo old = all.get(s.id);
    if ((old == null || !old.isDynamic()) && room(activity) <= 0) { // the least important one makes room
      s.copy().complete(activity);
      ShortcutInfo last = null;
      for (ShortcutInfo other : all.values())
        if (other.isDynamic() && activity.equals(other.activity) && (last == null || other.rank > last.rank)) last = other;
      if (last != null) removeDynamic(last);
    }
    put(s);
  }
  public synchronized boolean updateShortcuts(List<ShortcutInfo> list) {
    for (ShortcutInfo s : list) changeable(s.id);
    for (ShortcutInfo s : list) if (all.containsKey(s.id)) all.get(s.id).join(s);
    return true;
  }
  // A dynamic or manifest shortcut can also be pinned. Removing it from the dynamic
  // list leaves the launcher's copy available for updates, including disable and enable.
  private void removeDynamic(ShortcutInfo s) {
    if (s == null || !s.isDynamic()) return;
    if (!s.isPinned()) all.remove(s.id);
    else {
      s.flags &= ~ShortcutInfo.DYNAMIC;
      s.rank = 0;
      s.changed = System.currentTimeMillis();
    }
  }
  public synchronized void removeAllDynamicShortcuts() {
    for (ShortcutInfo s : new ArrayList<>(all.values())) removeDynamic(s);
  }
  public synchronized void removeDynamicShortcuts(List<String> ids) {
    changeable(ids);
    for (String id : ids) removeDynamic(all.get(id));
  }
  public synchronized void removeLongLivedShortcuts(List<String> ids) {
    removeDynamicShortcuts(ids);
    for (String id : ids) if (all.containsKey(id)) all.get(id).flags &= ~ShortcutInfo.LONG_LIVED;
  }
  public void disableShortcuts(List<String> ids) { disableShortcuts(ids, (CharSequence) null); }
  public void disableShortcuts(List<String> ids, int message) { disableShortcuts(ids, context.getText(message)); }
  public void disableShortcuts(List<String> ids, String message) { disableShortcuts(ids, (CharSequence) message); }
  public synchronized void disableShortcuts(List<String> ids, CharSequence message) {
    removeDynamicShortcuts(ids);
    for (String id : ids) {
      ShortcutInfo s = all.get(id);
      if (s == null) continue;
      s.enabled = false;
      s.reason = ShortcutInfo.DISABLED_REASON_BY_APP;
      if (message != null) s.disabled = message;
      s.changed = System.currentTimeMillis();
    }
  }
  public synchronized void enableShortcuts(List<String> ids) {
    changeable(ids);
    for (String id : ids) {
      ShortcutInfo s = all.get(id);
      if (s == null || s.enabled) continue;
      s.enabled = true;
      s.reason = ShortcutInfo.DISABLED_REASON_NOT_DISABLED;
      s.changed = System.currentTimeMillis();
    }
  }

  public synchronized List<ShortcutInfo> getDynamicShortcuts() { return with(ShortcutInfo.DYNAMIC); }
  public synchronized List<ShortcutInfo> getPinnedShortcuts() { return with(ShortcutInfo.PINNED); }
  public synchronized List<ShortcutInfo> getManifestShortcuts() { declared(); return with(ShortcutInfo.MANIFEST); }
  public synchronized List<ShortcutInfo> getShortcuts(int match) {
    declared();
    return with(((match & FLAG_MATCH_DYNAMIC) == 0 ? 0 : ShortcutInfo.DYNAMIC)
        | ((match & FLAG_MATCH_MANIFEST) == 0 ? 0 : ShortcutInfo.MANIFEST)
        | ((match & FLAG_MATCH_PINNED) == 0 ? 0 : ShortcutInfo.PINNED));
  }
  public int getMaxShortcutCountPerActivity() { return MAX; }
  public boolean isRateLimitingActive() { return false; }
  public int getIconMaxWidth() { return ICON; }
  public int getIconMaxHeight() { return ICON; }
  public void reportShortcutUsed(String id) {
    if (id == null) throw new NullPointerException("shortcutId cannot be null");
  } // a hint for the launcher's own ranking
  public boolean isRequestPinShortcutSupported() { return true; }

  /** An existing enabled shortcut can be pinned by ID alone. Preparing a result never installs a new shortcut. */
  private ShortcutInfo pinTarget(ShortcutInfo given) {
    if (!context.getPackageName().equals(given.pkg)) throw new IllegalArgumentException("Shortcut belongs to another package");
    declared();
    ShortcutInfo existing = all.get(given.id);
    if (existing != null) {
      if (!existing.isEnabled()) throw new IllegalArgumentException("Shortcut is disabled: " + given.id);
      return existing;
    }
    if (given.activity != null && !given.pkg.equals(given.activity.getPackageName()))
      throw new IllegalArgumentException("Shortcut activity belongs to another package");
    ShortcutInfo s = given.copy();
    s.complete(main());
    s.icon = given.icon;
    s.flags &= ShortcutInfo.LONG_LIVED;
    s.rank = 0;
    return s;
  }

  public boolean requestPinShortcut(ShortcutInfo shortcut, IntentSender result) {
    synchronized (this) {
      ShortcutInfo s = pinTarget(shortcut);
      s.flags |= ShortcutInfo.PINNED;
      s.changed = System.currentTimeMillis();
      all.put(s.id, s);
    }
    // A receiver may immediately query or change the pin. Never call it with the store locked.
    if (result != null) {
      try { result.sendIntent(context, 0, null, null, null); }
      catch (IntentSender.SendIntentException e) { throw new IllegalStateException("Cannot send shortcut result", e); }
    }
    return true;
  }

  public synchronized Intent createShortcutResultIntent(ShortcutInfo shortcut) {
    ShortcutInfo s = pinTarget(shortcut);
    return new Intent().putExtra(Intent.EXTRA_SHORTCUT_ID, s.id).putExtra(Intent.EXTRA_SHORTCUT_NAME, s.label.toString())
        .putExtra(Intent.EXTRA_SHORTCUT_INTENT, s.getIntent());
  }
}
