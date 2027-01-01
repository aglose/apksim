package android.appwidget;

import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.content.res.XmlResourceParser;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.os.SystemClock;
import android.os.UserHandle;
import android.util.DisplayMetrics;
import android.util.Log;
import android.util.Xml;
import android.widget.RemoteViews;
import dev.apksim.WidgetSystem;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** Manages AppWidget providers, bindings, updates, previews and host listeners for this app. */
public class AppWidgetManager {
  public static final String ACTION_APPWIDGET_BIND = "android.appwidget.action.APPWIDGET_BIND";
  public static final String ACTION_APPWIDGET_CONFIGURE = "android.appwidget.action.APPWIDGET_CONFIGURE";
  public static final String ACTION_APPWIDGET_DELETED = "android.appwidget.action.APPWIDGET_DELETED";
  public static final String ACTION_APPWIDGET_DISABLED = "android.appwidget.action.APPWIDGET_DISABLED";
  public static final String ACTION_APPWIDGET_ENABLED = "android.appwidget.action.APPWIDGET_ENABLED";
  public static final String ACTION_APPWIDGET_HOST_RESTORED = "android.appwidget.action.APPWIDGET_HOST_RESTORED";
  public static final String ACTION_APPWIDGET_OPTIONS_CHANGED = "android.appwidget.action.APPWIDGET_UPDATE_OPTIONS";
  public static final String ACTION_APPWIDGET_PICK = "android.appwidget.action.APPWIDGET_PICK";
  public static final String ACTION_APPWIDGET_RESTORED = "android.appwidget.action.APPWIDGET_RESTORED";
  public static final String ACTION_APPWIDGET_UPDATE = "android.appwidget.action.APPWIDGET_UPDATE";

  public static final String EXTRA_APPWIDGET_ID = "appWidgetId";
  public static final String EXTRA_APPWIDGET_IDS = "appWidgetIds";
  public static final String EXTRA_APPWIDGET_OLD_IDS = "appWidgetOldIds";
  public static final String EXTRA_APPWIDGET_OPTIONS = "appWidgetOptions";
  public static final String EXTRA_APPWIDGET_PREVIEW = "appWidgetPreview";
  public static final String EXTRA_APPWIDGET_PROVIDER = "appWidgetProvider";
  public static final String EXTRA_APPWIDGET_PROVIDER_PROFILE = "appWidgetProviderProfile";
  public static final String EXTRA_CUSTOM_EXTRAS = "customExtras";
  public static final String EXTRA_CUSTOM_INFO = "customInfo";
  public static final String EXTRA_HOST_ID = "hostId";

  public static final int INVALID_APPWIDGET_ID = 0;
  public static final String META_DATA_APPWIDGET_PROVIDER = "android.appwidget.provider";

  public static final String OPTION_APPWIDGET_DISPLAY_ID = "appWidgetDisplayId";
  public static final String OPTION_APPWIDGET_HOST_CATEGORY = "appWidgetCategory";
  public static final String OPTION_APPWIDGET_MAX_HEIGHT = "appWidgetMaxHeight";
  public static final String OPTION_APPWIDGET_MAX_WIDTH = "appWidgetMaxWidth";
  public static final String OPTION_APPWIDGET_MIN_HEIGHT = "appWidgetMinHeight";
  public static final String OPTION_APPWIDGET_MIN_WIDTH = "appWidgetMinWidth";
  public static final String OPTION_APPWIDGET_RESTORE_COMPLETED = "appWidgetRestoreCompleted";
  public static final String OPTION_APPWIDGET_SIZES = "appWidgetSizes";

  private static final String TAG = "AppWidgetService";
  private static final int VIEWS = 0, PROVIDER = 1;
  private static final int[] CATEGORIES = {
      AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN,
      AppWidgetProviderInfo.WIDGET_CATEGORY_KEYGUARD,
      AppWidgetProviderInfo.WIDGET_CATEGORY_SEARCHBOX
  };
  // Sorted strictly ascending by resource id, as Resources.obtainAttributes expects.
  private static final int[] PROVIDER_ATTRS = {
      android.R.attr.description,           // 0
      android.R.attr.minWidth,              // 1
      android.R.attr.minHeight,             // 2
      android.R.attr.updatePeriodMillis,    // 3
      android.R.attr.initialLayout,         // 4
      android.R.attr.configure,             // 5
      android.R.attr.previewImage,          // 6
      android.R.attr.autoAdvanceViewId,     // 7
      android.R.attr.resizeMode,            // 8
      android.R.attr.minResizeWidth,        // 9
      android.R.attr.minResizeHeight,       // 10
      android.R.attr.initialKeyguardLayout, // 11
      android.R.attr.widgetCategory,        // 12
      android.R.attr.widgetFeatures,        // 13
      android.R.attr.previewLayout,         // 14
      android.R.attr.maxResizeWidth,        // 15
      android.R.attr.maxResizeHeight,       // 16
      android.R.attr.targetCellWidth,       // 17
      android.R.attr.targetCellHeight       // 18
  };

  private static final class Widget {
    final int id;
    final int hostId;
    AppWidgetProviderInfo info;
    Bundle options = new Bundle();
    RemoteViews views;
    boolean configuring;
    int updates;
    long lastUpdate = -1;
    final Map<Integer, Long> news = new HashMap<>();

    Widget(int id, int hostId) {
      this.id = id;
      this.hostId = hostId;
    }
  }

  private static final class Listener {
    AppWidgetHost host;
    long heard;
  }

  private static final class Changed {
    String metaData = META_DATA_APPWIDGET_PROVIDER;
    final Map<Integer, RemoteViews> previews = new HashMap<>();
  }

  private static AppWidgetManager current;
  private final Context context;
  private final Handler main = new Handler(Looper.getMainLooper());
  private final Map<Integer, Widget> widgets = new LinkedHashMap<>();
  private final Map<Integer, Listener> hosts = new HashMap<>();
  /** dev.apksim.WidgetScreen.HOST_ID. */
  private static final int HOME_HOST = Integer.MIN_VALUE;
  private final Map<ComponentName, Changed> changed = new HashMap<>();
  private int lastId;
  private long lastNews;

  AppWidgetManager() {
    this.context = null;
  }

  public AppWidgetManager(Context context) {
    this.context = context.getApplicationContext() != null ? context.getApplicationContext() : context;
    current = this;
  }

  public static AppWidgetManager getInstance(Context context) {
    return (AppWidgetManager) context.getSystemService(Context.APPWIDGET_SERVICE);
  }

  static boolean configuresFirst(AppWidgetProviderInfo info) {
    return info.configure != null && (info.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_CONFIGURATION_OPTIONAL) == 0;
  }

  synchronized int updates(int id) {
    Widget w = widgets.get(id);
    return w == null ? 0 : w.updates;
  }

  synchronized long lastUpdate(int id) {
    Widget w = widgets.get(id);
    return w == null ? -1 : w.lastUpdate;
  }

  static void configured(int id) {
    AppWidgetManager m = current;
    if (m != null) m.setConfigActivityComplete(id);
  }

  static void deleteAllHosts() {
    AppWidgetManager m = current;
    if (m != null) m.deleteAllHostsInternal();
  }

  private Changed changed(ComponentName provider) {
    Changed c = changed.get(provider);
    if (c == null) {
      c = new Changed();
      changed.put(provider, c);
    }
    return c;
  }

  private synchronized List<AppWidgetProviderInfo> providers() {
    List<AppWidgetProviderInfo> out = new ArrayList<>();
    if (context == null) return out;
    Intent query = new Intent(ACTION_APPWIDGET_UPDATE).setPackage(context.getPackageName());
    List<ResolveInfo> resolved = context.getPackageManager().queryBroadcastReceivers(query, PackageManager.GET_META_DATA);
    for (ResolveInfo r : resolved) {
      if (r.activityInfo == null) continue;
      ComponentName name = new ComponentName(r.activityInfo.packageName, r.activityInfo.name);
      AppWidgetProviderInfo info = parse(name, r.activityInfo, changed(name).metaData);
      if (info != null) out.add(info);
    }
    return out;
  }

  private synchronized AppWidgetProviderInfo provider(ComponentName name) {
    if (name == null) return null;
    for (AppWidgetProviderInfo info : providers()) {
      if (name.equals(info.provider)) return info;
    }
    return null;
  }

  private AppWidgetProviderInfo known(ComponentName provider) {
    AppWidgetProviderInfo info = provider(provider);
    if (info == null) throw new IllegalArgumentException(provider + " is not a valid AppWidget provider");
    return info;
  }

  private AppWidgetProviderInfo parse(ComponentName name, ActivityInfo receiver, String metaData) {
    PackageManager pm = context.getPackageManager();
    try (XmlResourceParser parser = receiver.loadXmlMetaData(pm, metaData)) {
      if (parser == null) return null;
      int type;
      do {
        type = parser.next();
      } while (type != XmlPullParser.END_DOCUMENT && type != XmlPullParser.START_TAG);
      if (!"appwidget-provider".equals(parser.getName())) return null;
      AppWidgetProviderInfo info = new AppWidgetProviderInfo();
      info.provider = name;
      info.providerInfo = receiver;
      TypedArray a = context.getResources().obtainAttributes(Xml.asAttributeSet(parser), PROVIDER_ATTRS);
      try {
        info.descriptionRes = a.getResourceId(0, 0);
        info.minWidth = a.getDimensionPixelOffset(1, 0);
        info.minHeight = a.getDimensionPixelOffset(2, 0);
        info.updatePeriodMillis = a.getInt(3, 0);
        info.initialLayout = a.getResourceId(4, 0);
        String configure = a.getString(5);
        if (configure != null) {
          if (configure.startsWith(".")) configure = name.getPackageName() + configure;
          info.configure = new ComponentName(name.getPackageName(), configure);
        }
        info.previewImage = a.getResourceId(6, 0);
        info.autoAdvanceViewId = a.getResourceId(7, -1);
        info.resizeMode = a.getInt(8, AppWidgetProviderInfo.RESIZE_NONE);
        info.minResizeWidth = a.getDimensionPixelOffset(9, info.minWidth);
        info.minResizeHeight = a.getDimensionPixelOffset(10, info.minHeight);
        info.initialKeyguardLayout = a.getResourceId(11, 0);
        info.widgetCategory = a.getInt(12, AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN);
        info.widgetFeatures = a.getInt(13, 0);
        info.previewLayout = a.getResourceId(14, 0);
        info.maxResizeWidth = a.getDimensionPixelOffset(15, 0);
        info.maxResizeHeight = a.getDimensionPixelOffset(16, 0);
        info.targetCellWidth = a.getInt(17, 0);
        info.targetCellHeight = a.getInt(18, 0);
      } finally {
        a.recycle();
      }
      CharSequence loaded = receiver.loadLabel(pm);
      info.label = loaded == null ? "" : loaded.toString();
      info.icon = receiver.getIconResource();
      for (Integer category : changed(name).previews.keySet()) info.generatedPreviewCategories |= category;
      return info;
    } catch (IOException | XmlPullParserException | Resources.NotFoundException e) {
      Log.w(TAG, "XML parsing failed for AppWidget provider " + name.flattenToShortString(), e);
      return null;
    }
  }

  public List<AppWidgetProviderInfo> getInstalledProviders() {
    return getInstalledProvidersForProfile(Process.myUserHandle());
  }

  public List<AppWidgetProviderInfo> getInstalledProvidersForProfile(UserHandle profile) {
    return getInstalledProvidersForPackage(null, profile);
  }

  public List<AppWidgetProviderInfo> getInstalledProvidersForPackage(String packageName, UserHandle profile) {
    List<AppWidgetProviderInfo> out = new ArrayList<>();
    for (AppWidgetProviderInfo info : providers()) {
      if ((info.widgetCategory & AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN) == 0) continue;
      if (packageName == null || packageName.equals(info.provider.getPackageName())) out.add(info.clone());
    }
    return out;
  }

  public synchronized void updateAppWidgetProviderInfo(ComponentName provider, String metaDataKey) {
    AppWidgetProviderInfo old = known(provider);
    Changed c = changed(provider);
    String key = metaDataKey == null ? META_DATA_APPWIDGET_PROVIDER : metaDataKey;
    if (key.equals(c.metaData)) return;
    AppWidgetProviderInfo info = parse(provider, old.providerInfo, key);
    if (info == null) throw new IllegalArgumentException("Unable to parse " + key + " meta-data to a valid AppWidget provider");
    c.metaData = key;
    for (Widget w : of(provider)) {
      w.info = info;
      tell(w, PROVIDER);
      tell(w, VIEWS);
    }
    tellProvidersChanged();
  }

  public synchronized boolean setWidgetPreview(ComponentName provider, int widgetCategories, RemoteViews preview) {
    known(provider);
    if (preview == null) throw new NullPointerException("preview");
    for (int category : CATEGORIES) {
      if ((widgetCategories & category) != 0) changed(provider).previews.put(category, copy(preview));
    }
    tellProvidersChanged();
    return true;
  }

  public synchronized RemoteViews getWidgetPreview(ComponentName provider, UserHandle profile, int widgetCategory) {
    if (provider == null) return null;
    Changed c = changed.get(provider);
    if (c == null) return null;
    for (int category : CATEGORIES) {
      if ((widgetCategory & category) != 0) {
        RemoteViews preview = c.previews.get(category);
        if (preview != null) return copy(preview);
      }
    }
    return null;
  }

  public synchronized void removeWidgetPreview(ComponentName provider, int widgetCategories) {
    known(provider);
    if (changed(provider).previews.keySet().removeIf(c -> (widgetCategories & c) != 0)) tellProvidersChanged();
  }

  public boolean bindAppWidgetIdIfAllowed(int appWidgetId, ComponentName provider) {
    return bindAppWidgetIdIfAllowed(appWidgetId, Process.myUserHandle(), provider, null);
  }

  public boolean bindAppWidgetIdIfAllowed(int appWidgetId, ComponentName provider, Bundle options) {
    return bindAppWidgetIdIfAllowed(appWidgetId, Process.myUserHandle(), provider, options);
  }

  public synchronized boolean bindAppWidgetIdIfAllowed(int appWidgetId, UserHandle user, ComponentName provider, Bundle options) {
    Widget w = widgets.get(appWidgetId);
    if (w == null || w.info != null) return false;
    AppWidgetProviderInfo info = provider(provider);
    if (info == null) return false;
    boolean first = of(provider).isEmpty();
    w.info = info;
    w.options = options == null ? new Bundle() : new Bundle(options);
    if (!w.options.containsKey(OPTION_APPWIDGET_HOST_CATEGORY)) {
      w.options.putInt(OPTION_APPWIDGET_HOST_CATEGORY, AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN);
    }
    w.configuring = configuresFirst(info);
    if (first) send(new Intent(ACTION_APPWIDGET_ENABLED), provider);
    askForUpdate(provider, appWidgetId);
    return true;
  }

  public synchronized int[] getAppWidgetIds(ComponentName provider) {
    return ids(of(provider));
  }

  public synchronized AppWidgetProviderInfo getAppWidgetInfo(int appWidgetId) {
    Widget w = widgets.get(appWidgetId);
    return w == null || w.info == null ? null : w.info.clone();
  }

  public synchronized Bundle getAppWidgetOptions(int appWidgetId) {
    Widget w = widgets.get(appWidgetId);
    return w == null ? new Bundle() : new Bundle(w.options);
  }

  public synchronized void updateAppWidgetOptions(int appWidgetId, Bundle options) {
    Widget w = widgets.get(appWidgetId);
    if (w == null || w.info == null || options == null) return;
    w.options.putAll(options);
    send(new Intent(ACTION_APPWIDGET_OPTIONS_CHANGED)
        .putExtra(EXTRA_APPWIDGET_ID, appWidgetId)
        .putExtra(EXTRA_APPWIDGET_OPTIONS, new Bundle(w.options)), w.info.provider);
  }

  public void updateAppWidget(int[] appWidgetIds, RemoteViews views) {
    update(appWidgetIds, views, false);
  }

  public void updateAppWidget(int appWidgetId, RemoteViews views) {
    update(new int[]{appWidgetId}, views, false);
  }

  public void updateAppWidget(ComponentName provider, RemoteViews views) {
    update(getAppWidgetIds(provider), views, false);
  }

  public void partiallyUpdateAppWidget(int[] appWidgetIds, RemoteViews views) {
    update(appWidgetIds, views, true);
  }

  public void partiallyUpdateAppWidget(int appWidgetId, RemoteViews views) {
    update(new int[]{appWidgetId}, views, true);
  }

  private long maxBitmapMemory() {
    DisplayMetrics screen = context.getResources().getDisplayMetrics();
    return 6L * screen.widthPixels * screen.heightPixels;
  }

  private synchronized void update(int[] appWidgetIds, RemoteViews views, boolean partial) {
    if (appWidgetIds == null) return;
    long limit = maxBitmapMemory();
    for (int id : appWidgetIds) {
      Widget w = widgets.get(id);
      if (w == null || w.info == null) continue;
      if (partial && w.views != null) w.views.mergeRemoteViews(copy(views));
      else w.views = copy(views);
      long used = w.views == null ? 0L : w.views.estimateMemoryUsage();
      if (used > limit) {
        w.views = null;
        throw new IllegalArgumentException("RemoteViews for widget update exceeds maximum bitmap memory usage (used: "
            + used + ", max: " + limit + ")");
      }
      w.updates++;
      w.lastUpdate = SystemClock.uptimeMillis();
      tell(w, VIEWS);
    }
  }

  public synchronized void notifyAppWidgetViewDataChanged(int[] appWidgetIds, int viewId) {
    if (appWidgetIds == null || viewId == VIEWS || viewId == PROVIDER) return;
    for (int id : appWidgetIds) {
      Widget w = widgets.get(id);
      if (w != null && w.info != null) tell(w, viewId);
    }
  }

  public void notifyAppWidgetViewDataChanged(int appWidgetId, int viewId) {
    notifyAppWidgetViewDataChanged(new int[]{appWidgetId}, viewId);
  }

  public boolean isRequestPinAppWidgetSupported() {
    return !WidgetSystem.testRun();
  }

  public boolean requestPinAppWidget(ComponentName provider, Bundle extras, PendingIntent successCallback) {
    AppWidgetProviderInfo info = provider(provider);
    if (info == null || !isRequestPinAppWidgetSupported()) return false;
    if ((info.widgetCategory & AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN) == 0) return false;
    return WidgetSystem.requestPin(context, info.provider, extras, successCallback == null ? null : successCallback.getIntentSender());
  }

  public List<AppWidgetEvent> queryAppWidgetEvents(long start, long end) {
    return new ArrayList<>();
  }

  // ---- host bridge ----

  synchronized int allocateAppWidgetId(int hostId) {
    Widget w = new Widget(++lastId, hostId);
    widgets.put(w.id, w);
    return w.id;
  }

  synchronized void startListening(AppWidgetHost host, int hostId) {
    Listener listener = hosts.get(hostId);
    if (listener == null) {
      listener = new Listener();
      hosts.put(hostId, listener);
    }
    listener.host = host;
    long heard = listener.heard;
    for (Widget w : widgets.values()) {
      if (w.hostId != hostId) continue;
      List<Map.Entry<Integer, Long>> missed = new ArrayList<>();
      for (Map.Entry<Integer, Long> entry : w.news.entrySet()) {
        if (entry.getValue() > heard) missed.add(entry);
      }
      missed.sort(Comparator.comparingLong(Map.Entry::getValue));
      for (Map.Entry<Integer, Long> entry : missed) {
        int kind = entry.getKey();
        if (kind == VIEWS) host.postUpdate(w.id, copy(w.views));
        else if (kind == PROVIDER && w.info != null) host.postProviderChanged(w.id, w.info.clone());
        else host.postViewDataChanged(w.id, kind);
      }
    }
    listener.heard = lastNews;
  }

  synchronized void stopListening(int hostId) {
    Listener listener = hosts.get(hostId);
    if (listener != null) listener.host = null;
  }

  synchronized RemoteViews getAppWidgetViews(int appWidgetId) {
    Widget w = widgets.get(appWidgetId);
    return w == null ? null : copy(w.views);
  }

  synchronized int[] getAppWidgetIdsForHost(int hostId) {
    List<Widget> its = new ArrayList<>();
    for (Widget w : widgets.values()) if (w.hostId == hostId) its.add(w);
    return ids(its);
  }

  synchronized void deleteAppWidgetId(int appWidgetId) {
    Widget w = widgets.remove(appWidgetId);
    if (w == null || w.info == null) return;
    Listener listener = hosts.get(w.hostId);
    if (listener != null && listener.host != null) listener.host.postRemoved(appWidgetId);
    ComponentName provider = w.info.provider;
    send(new Intent(ACTION_APPWIDGET_DELETED).putExtra(EXTRA_APPWIDGET_ID, appWidgetId), provider);
    if (of(provider).isEmpty()) send(new Intent(ACTION_APPWIDGET_DISABLED), provider);
  }

  synchronized void deleteHost(int hostId) {
    for (int id : getAppWidgetIdsForHost(hostId)) deleteAppWidgetId(id);
    hosts.remove(hostId);
  }

  /** The app's: not the home screen's, which is another app on a device. */
  private synchronized void deleteAllHostsInternal() {
    for (Widget w : new ArrayList<>(widgets.values())) if (w.hostId != HOME_HOST) deleteAppWidgetId(w.id);
    hosts.keySet().removeIf(host -> host != HOME_HOST);
  }

  private synchronized void setConfigActivityComplete(int id) {
    Widget w = widgets.get(id);
    if (w == null || w.info == null || !w.configuring) return;
    w.configuring = false;
    askForUpdate(w.info.provider, id);
  }

  void askForUpdate(ComponentName provider, int... ids) {
    send(new Intent(ACTION_APPWIDGET_UPDATE).putExtra(EXTRA_APPWIDGET_IDS, ids), provider);
  }

  private void send(Intent intent, ComponentName provider) {
    intent.setComponent(provider);
    main.post(() -> {
      try {
        Class<?> cls = context.getClassLoader().loadClass(provider.getClassName());
        Object instance = cls.getDeclaredConstructor().newInstance();
        if (instance instanceof android.content.BroadcastReceiver) {
          ((android.content.BroadcastReceiver) instance).onReceive(context, intent);
        }
      } catch (ReflectiveOperationException e) {
        Log.w(TAG, "Failed to deliver widget broadcast " + intent.getAction() + " to " + provider, e);
      }
    });
  }

  private void tell(Widget w, int kind) {
    long number = ++lastNews;
    w.news.put(kind, number);
    Listener listener = hosts.get(w.hostId);
    if (listener == null || listener.host == null) return;
    listener.heard = number;
    if (kind == VIEWS) listener.host.postUpdate(w.id, copy(w.views));
    else if (kind == PROVIDER && w.info != null) listener.host.postProviderChanged(w.id, w.info.clone());
    else listener.host.postViewDataChanged(w.id, kind);
  }

  private void tellProvidersChanged() {
    for (Listener listener : hosts.values()) {
      if (listener.host != null) listener.host.postProvidersChanged();
    }
  }

  private List<Widget> of(ComponentName provider) {
    List<Widget> its = new ArrayList<>();
    for (Widget w : widgets.values()) if (w.info != null && provider.equals(w.info.provider)) its.add(w);
    return its;
  }

  private static int[] ids(List<Widget> list) {
    int[] out = new int[list.size()];
    for (int i = 0; i < list.size(); i++) out[i] = list.get(i).id;
    return out;
  }

  private static RemoteViews copy(RemoteViews rv) {
    return rv == null ? null : new RemoteViews(rv);
  }
}
