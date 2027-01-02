package dev.apksim;

import android.app.Application;
import android.app.PendingIntent;
import android.appwidget.AppWidgetHost;
import android.appwidget.AppWidgetHostView;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProviderInfo;
import android.appwidget.PendingHostUpdate;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentSender;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ParceledListSlice;
import android.content.pm.ResolveInfo;
import android.content.res.Resources;
import android.content.res.TypedArray;
import android.content.res.XmlResourceParser;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Process;
import android.os.RemoteException;
import android.os.SystemClock;
import android.util.DisplayMetrics;
import android.util.Log;
import android.util.TypedValue;
import android.util.Xml;
import android.widget.RemoteViews;
import com.android.internal.R;
import com.android.internal.appwidget.IAppWidgetHost;
import com.android.internal.appwidget.IAppWidgetService;
import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Function;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowViewGroup;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/**
 * App widgets: the system's part, as AppWidgetService plays it for an app that offers widgets and for one that hosts them.
 * The framework's own AppWidgetManager, AppWidgetHost and AppWidgetHostView run on top of it, in place of Robolectric's
 * stand-ins, which know no provider of the app's, refuse an update for a widget no test made, and draw none. The one
 * provider is the app itself (its manifest), and every caller too, so there is no caller to check. The launcher that
 * shows them is {@link WidgetScreen}. Made when the app first asks for its AppWidgetManager. docs/internals/app-widgets.md.
 */
final class AppWidgets extends IAppWidgetService.Default {
  private static final String TAG = "AppWidgetService";
  /** The least time between two updates the system sends by itself (AppWidgetServiceImpl.MIN_UPDATE_PERIOD). */
  private static final long MIN_UPDATE_PERIOD = 30 * 60_000L;
  /** Kinds of news for a host, as the service numbers them; any other key is the id of a view whose items changed. */
  private static final int VIEWS = 0, PROVIDER = 1;
  private static final int[] CATEGORIES = {AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN,
      AppWidgetProviderInfo.WIDGET_CATEGORY_KEYGUARD, AppWidgetProviderInfo.WIDGET_CATEGORY_SEARCHBOX};

  static final AppWidgets SERVICE = new AppWidgets();

  /** A widget a host has an id for, bound to its provider or not yet. */
  static final class Widget {
    final int id;
    final int hostId;
    /** As parsed: sizes are raw dimensions, which the AppWidgetManager turns into pixels in its copy. Null: not bound. */
    AppWidgetProviderInfo info;
    Bundle options = new Bundle();
    /** What the app last sent, with its partial updates merged in. */
    RemoteViews views;
    boolean configuring;
    int updates;
    long lastUpdate = -1;
    /** The number of the last news of each kind: what a host that listens again has missed. */
    final Map<Integer, Long> news = new HashMap<>();

    Widget(int id, int hostId) {
      this.id = id;
      this.hostId = hostId;
    }
  }

  private static final class Listener {
    IAppWidgetHost callbacks;
    long heard;
  }

  /** What the app changed about a provider while it runs. */
  private static final class Changed {
    String metaData = AppWidgetManager.META_DATA_APPWIDGET_PROVIDER;
    final Map<Integer, RemoteViews> previews = new HashMap<>();
    Runnable tick;
  }

  private final Binder binder = new Binder();
  private final Map<Integer, Widget> widgets = new LinkedHashMap<>();
  private final Map<Integer, Listener> hosts = new HashMap<>();
  private final Map<ComponentName, Changed> changed = new HashMap<>();
  private int lastId;
  private long lastNews;

  private AppWidgets() {
    binder.attachInterface(this, IAppWidgetService.Stub.DESCRIPTOR);
  }

  @Override
  public IBinder asBinder() {
    return binder;
  }

  /** Between tests: a device after its launcher and the app were cleared. */
  static void reset() {
    synchronized (SERVICE) {
      SERVICE.widgets.clear();
      SERVICE.hosts.clear();
      for (Changed c : SERVICE.changed.values()) c.tick = null;
      SERVICE.changed.clear();
      SERVICE.lastId = 0;
    }
  }

  private static Application app() {
    return RuntimeEnvironment.getApplication();
  }

  private static void onMain(Runnable r) {
    new Handler(Looper.getMainLooper()).post(r);
  }

  // Providers

  /** The manifest's receivers of APPWIDGET_UPDATE with a provider's meta-data, but for those the app has disabled. */
  synchronized List<AppWidgetProviderInfo> providers() {
    Application app = app();
    List<AppWidgetProviderInfo> out = new ArrayList<>();
    for (ResolveInfo r : app.getPackageManager().queryBroadcastReceivers(
        new Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).setPackage(app.getPackageName()), PackageManager.GET_META_DATA)) {
      ComponentName name = new ComponentName(r.activityInfo.packageName, r.activityInfo.name);
      AppWidgetProviderInfo info = parse(app, name, r.activityInfo, changed(name).metaData);
      if (info != null) out.add(info);
    }
    return out;
  }

  synchronized AppWidgetProviderInfo provider(ComponentName name) {
    for (AppWidgetProviderInfo info : providers()) {
      if (info.provider.equals(name)) return info;
    }
    return null;
  }

  private Changed changed(ComponentName provider) {
    return changed.computeIfAbsent(provider, p -> new Changed());
  }

  /** AppWidgetServiceImpl.parseAppWidgetProviderInfo. */
  private AppWidgetProviderInfo parse(Application app, ComponentName name, ActivityInfo receiver, String metaData) {
    PackageManager pm = app.getPackageManager();
    try (XmlResourceParser parser = receiver.loadXmlMetaData(pm, metaData)) {
      if (parser == null) {
        Log.w(TAG, "No " + metaData + " meta-data for AppWidget provider '" + name.flattenToShortString() + "'");
        return null;
      }
      int type;
      do {
        type = parser.next();
      } while (type != XmlPullParser.END_DOCUMENT && type != XmlPullParser.START_TAG);
      if (!"appwidget-provider".equals(parser.getName())) {
        Log.w(TAG, "Meta-data does not start with appwidget-provider tag for AppWidget provider " + name.flattenToShortString());
        return null;
      }
      AppWidgetProviderInfo info = new AppWidgetProviderInfo();
      info.provider = name;
      info.providerInfo = receiver;
      TypedArray a = app.getResources().obtainAttributes(Xml.asAttributeSet(parser), R.styleable.AppWidgetProviderInfo);
      info.minWidth = dimension(a, R.styleable.AppWidgetProviderInfo_minWidth, 0);
      info.minHeight = dimension(a, R.styleable.AppWidgetProviderInfo_minHeight, 0);
      info.minResizeWidth = dimension(a, R.styleable.AppWidgetProviderInfo_minResizeWidth, info.minWidth);
      info.minResizeHeight = dimension(a, R.styleable.AppWidgetProviderInfo_minResizeHeight, info.minHeight);
      info.maxResizeWidth = dimension(a, R.styleable.AppWidgetProviderInfo_maxResizeWidth, 0);
      info.maxResizeHeight = dimension(a, R.styleable.AppWidgetProviderInfo_maxResizeHeight, 0);
      info.targetCellWidth = a.getInt(R.styleable.AppWidgetProviderInfo_targetCellWidth, 0);
      info.targetCellHeight = a.getInt(R.styleable.AppWidgetProviderInfo_targetCellHeight, 0);
      info.updatePeriodMillis = a.getInt(R.styleable.AppWidgetProviderInfo_updatePeriodMillis, 0);
      info.initialLayout = a.getResourceId(R.styleable.AppWidgetProviderInfo_initialLayout, 0);
      info.initialKeyguardLayout = a.getResourceId(R.styleable.AppWidgetProviderInfo_initialKeyguardLayout, 0);
      String configure = a.getString(R.styleable.AppWidgetProviderInfo_configure);
      if (configure != null) info.configure = new ComponentName(name.getPackageName(), configure);
      info.label = receiver.loadLabel(pm).toString();
      info.icon = receiver.getIconResource();
      info.previewImage = a.getResourceId(R.styleable.AppWidgetProviderInfo_previewImage, 0);
      info.previewLayout = a.getResourceId(R.styleable.AppWidgetProviderInfo_previewLayout, 0);
      info.autoAdvanceViewId = a.getResourceId(R.styleable.AppWidgetProviderInfo_autoAdvanceViewId, -1);
      info.resizeMode = a.getInt(R.styleable.AppWidgetProviderInfo_resizeMode, AppWidgetProviderInfo.RESIZE_NONE);
      info.widgetCategory = a.getInt(R.styleable.AppWidgetProviderInfo_widgetCategory,
          AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN);
      info.widgetFeatures = a.getInt(R.styleable.AppWidgetProviderInfo_widgetFeatures, 0);
      info.descriptionRes = a.getResourceId(R.styleable.AppWidgetProviderInfo_description, 0);
      for (int category : changed(name).previews.keySet()) info.generatedPreviewCategories |= category;
      a.recycle();
      return info;
    } catch (IOException | XmlPullParserException | Resources.NotFoundException e) {
      Log.w(TAG, "XML parsing failed for AppWidget provider " + name.flattenToShortString(), e);
      return null;
    }
  }

  private static int dimension(TypedArray a, int index, int otherwise) {
    TypedValue v = a.peekValue(index);
    return v != null ? v.data : otherwise;
  }

  @Override
  public ParceledListSlice getInstalledProvidersForProfile(int category, int profile, String packageName) {
    List<AppWidgetProviderInfo> out = new ArrayList<>();
    for (AppWidgetProviderInfo info : providers()) {
      if ((info.widgetCategory & category) == 0) continue;
      if (packageName == null || packageName.equals(info.provider.getPackageName())) out.add(info);
    }
    return new ParceledListSlice<>(out);
  }

  @Override
  public synchronized void updateAppWidgetProviderInfo(ComponentName provider, String metaData) {
    AppWidgetProviderInfo old = known(provider);
    Changed c = changed(provider);
    String key = metaData == null ? AppWidgetManager.META_DATA_APPWIDGET_PROVIDER : metaData;
    if (key.equals(c.metaData)) return;
    AppWidgetProviderInfo info = parse(app(), provider, old.providerInfo, key);
    if (info == null) throw new IllegalArgumentException("Unable to parse " + key + " meta-data to a valid AppWidget provider");
    c.metaData = key;
    for (Widget w : of(provider)) {
      w.info = info;
      tell(w, PROVIDER);
      tell(w, VIEWS);
    }
    tellProvidersChanged();
  }

  private AppWidgetProviderInfo known(ComponentName provider) {
    AppWidgetProviderInfo info = provider(provider);
    if (info == null) throw new IllegalArgumentException(provider + " is not a valid AppWidget provider");
    return info;
  }

  @Override
  public synchronized boolean setWidgetPreview(ComponentName provider, int categories, RemoteViews preview) {
    known(provider);
    for (int category : CATEGORIES) {
      if ((categories & category) != 0) changed(provider).previews.put(category, preview.clone());
    }
    tellProvidersChanged();
    return true;
  }

  @Override
  public synchronized RemoteViews getWidgetPreview(String caller, ComponentName provider, int profile, int category) {
    for (int c : CATEGORIES) {
      RemoteViews preview = (category & c) == 0 ? null : changed(provider).previews.get(c);
      if (preview != null) return preview.clone();
    }
    return null;
  }

  @Override
  public synchronized void removeWidgetPreview(ComponentName provider, int categories) {
    known(provider);
    if (changed(provider).previews.keySet().removeIf(c -> (categories & c) != 0)) tellProvidersChanged();
  }

  // Hosts

  @Override
  public synchronized ParceledListSlice startListening(IAppWidgetHost callbacks, String caller, int hostId, int[] ids) {
    Listener host = hosts.computeIfAbsent(hostId, h -> new Listener());
    host.callbacks = callbacks;
    List<PendingHostUpdate> missed = new ArrayList<>();
    for (int id : ids) {
      Widget w = widget(id, hostId);
      if (w == null) {
        missed.add(PendingHostUpdate.appWidgetRemoved(id));
        continue;
      }
      w.news.entrySet().stream().filter(n -> n.getValue() > host.heard).sorted(Map.Entry.comparingByValue()).forEach(n ->
          missed.add(switch (n.getKey()) {
            case VIEWS -> PendingHostUpdate.updateAppWidget(id, copy(w.views));
            case PROVIDER -> PendingHostUpdate.providerChanged(id, w.info.clone());
            default -> PendingHostUpdate.viewDataChanged(id, n.getKey());
          }));
    }
    host.heard = lastNews;
    return new ParceledListSlice<>(missed);
  }

  @Override
  public synchronized void stopListening(String caller, int hostId) {
    Listener host = hosts.get(hostId);
    if (host == null) return;
    host.callbacks = null;
  }

  @Override
  public synchronized int allocateAppWidgetId(String caller, int hostId) {
    Widget w = new Widget(++lastId, hostId);
    widgets.put(w.id, w);
    return w.id;
  }

  /**
   * A host asks the user first on a device (BIND_APPWIDGET is the system launcher's). Here the answer was "Always allow":
   * the only widgets there are to host are the app's own.
   */
  @Override
  public synchronized boolean bindAppWidgetId(String caller, int id, int profile, ComponentName provider, Bundle options) {
    Widget w = widgets.get(id);
    if (w == null || w.info != null) {
      Log.e(TAG, w == null ? "Bad widget id " + id : "Widget id " + id + " already bound to: " + w.info.provider);
      return false;
    }
    AppWidgetProviderInfo info = provider(provider);
    if (info == null) {
      Log.e(TAG, "No widget provider " + provider + " for profile " + profile);
      return false;
    }
    boolean first = of(provider).isEmpty();
    w.info = info;
    if (options != null) w.options = options.deepCopy();
    if (!w.options.containsKey(AppWidgetManager.OPTION_APPWIDGET_HOST_CATEGORY)) {
      w.options.putInt(AppWidgetManager.OPTION_APPWIDGET_HOST_CATEGORY, AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN);
    }
    w.configuring = configuresFirst(info);
    if (first) send(new Intent(AppWidgetManager.ACTION_APPWIDGET_ENABLED), provider);
    askForUpdate(provider, id);
    if (info.updatePeriodMillis > 0 && changed(provider).tick == null) tick(provider, info.updatePeriodMillis);
    return true;
  }

  static boolean configuresFirst(AppWidgetProviderInfo info) {
    return info.configure != null && (info.widgetFeatures & AppWidgetProviderInfo.WIDGET_FEATURE_CONFIGURATION_OPTIONAL) == 0;
  }

  /** The provider's updatePeriodMillis, which the system keeps for all of its widgets together. */
  private void tick(ComponentName provider, long period) {
    Changed c = changed(provider);
    Handler main = new Handler(Looper.getMainLooper());
    c.tick = new Runnable() {
      @Override
      public void run() {
        synchronized (AppWidgets.this) {
          if (c.tick != this) return;
          int[] ids = getAppWidgetIds(provider);
          if (ids.length == 0) {
            c.tick = null;
            return;
          }
          askForUpdate(provider, ids);
          main.postDelayed(this, Math.max(period, MIN_UPDATE_PERIOD));
        }
      }
    };
    main.postDelayed(c.tick, Math.max(period, MIN_UPDATE_PERIOD));
  }

  /** APPWIDGET_UPDATE for these widgets of the provider's. */
  void askForUpdate(ComponentName provider, int... ids) {
    send(new Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids), provider);
  }

  private static void send(Intent intent, ComponentName provider) {
    intent.setComponent(provider);
    onMain(() -> app().sendBroadcast(intent));
  }

  @Override
  public synchronized void deleteAppWidgetId(String caller, int id) {
    Widget w = widgets.remove(id);
    if (w == null || w.info == null) return;
    Listener host = hosts.get(w.hostId);
    if (host != null && host.callbacks != null) {
      try {
        host.callbacks.appWidgetRemoved(id);
      } catch (RemoteException e) {
        host.callbacks = null;
      }
    }
    ComponentName provider = w.info.provider;
    send(new Intent(AppWidgetManager.ACTION_APPWIDGET_DELETED).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id), provider);
    if (of(provider).isEmpty()) {
      changed(provider).tick = null;
      send(new Intent(AppWidgetManager.ACTION_APPWIDGET_DISABLED), provider);
    }
  }

  @Override
  public synchronized void deleteHost(String caller, int hostId) {
    for (int id : getAppWidgetIdsForHost(caller, hostId)) deleteAppWidgetId(caller, id);
    hosts.remove(hostId);
  }

  /** The calling app's: not the home screen's, which is another app on a device. */
  @Override
  public synchronized void deleteAllHosts() {
    for (Widget w : new ArrayList<>(widgets.values())) if (w.hostId != WidgetScreen.HOST_ID) deleteAppWidgetId(null, w.id);
    hosts.keySet().removeIf(host -> host != WidgetScreen.HOST_ID);
  }

  @Override
  public synchronized RemoteViews getAppWidgetViews(String caller, int id) {
    Widget w = widgets.get(id);
    return w == null ? null : copy(w.views);
  }

  @Override
  public synchronized int[] getAppWidgetIdsForHost(String caller, int hostId) {
    List<Widget> its = new ArrayList<>();
    for (Widget w : widgets.values()) if (w.hostId == hostId) its.add(w);
    return ids(its);
  }

  @Override
  public synchronized IntentSender createAppWidgetConfigIntentSender(String caller, int id, int flags) {
    Widget w = widgets.get(id);
    if (w == null) throw new IllegalArgumentException("Bad widget id " + id);
    if (w.info == null) throw new IllegalArgumentException("Widget not bound " + id);
    if (w.info.configure == null) return null;  // the AppWidgetHost throws ActivityNotFoundException
    return PendingIntent.getActivity(app(), id, configureIntent(w.info, id).setFlags(flags & ~Intent.IMMUTABLE_FLAGS),
        PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_ONE_SHOT | PendingIntent.FLAG_CANCEL_CURRENT).getIntentSender();
  }

  static Intent configureIntent(AppWidgetProviderInfo info, int id) {
    return new Intent(AppWidgetManager.ACTION_APPWIDGET_CONFIGURE).setComponent(info.configure)
        .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id);
  }

  @Override
  public synchronized boolean isFirstConfigActivityPending(String caller, int id) {
    Widget w = widgets.get(id);
    return w != null && w.configuring;
  }

  /** A widget's settings, opened with {@code intent}, were left with OK. On a device the system's activity between them and the host hears it. */
  static void configured(Intent intent) {
    SERVICE.setConfigActivityComplete(intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID));
  }

  @Override
  public synchronized void setConfigActivityComplete(int id) {
    Widget w = widgets.get(id);
    if (w == null || !w.configuring) return;
    w.configuring = false;
    askForUpdate(w.info.provider, id);
  }

  @Override
  public boolean hasBindAppWidgetPermission(String packageName, int user) {
    return true;
  }

  @Override
  public boolean bindRemoteViewsService(String caller, int id, Intent intent, android.app.IApplicationThread thread,
      IBinder activity, android.app.IServiceConnection connection, long flags) {
    throw new UnsupportedOperationException("bindRemoteViewsService is deprecated");  // Android 17's own answer
  }

  // Widgets

  synchronized Widget widget(int id) {
    return widgets.get(id);
  }

  private Widget widget(int id, int hostId) {
    Widget w = widgets.get(id);
    return w != null && w.hostId == hostId ? w : null;
  }

  private List<Widget> of(ComponentName provider) {
    List<Widget> its = new ArrayList<>();
    for (Widget w : widgets.values()) if (w.info != null && w.info.provider.equals(provider)) its.add(w);
    return its;
  }

  private static int[] ids(List<Widget> widgets) {
    return widgets.stream().mapToInt(w -> w.id).toArray();
  }

  @Override
  public synchronized int[] getAppWidgetIds(ComponentName provider) {
    return ids(of(provider));
  }

  @Override
  public synchronized boolean isBoundWidgetPackage(String packageName, int user) {
    return widgets.values().stream().anyMatch(w -> w.info != null && w.info.provider.getPackageName().equals(packageName));
  }

  @Override
  public synchronized AppWidgetProviderInfo getAppWidgetInfo(String caller, int id) {
    Widget w = widgets.get(id);
    return w == null || w.info == null ? null : w.info.clone();
  }

  @Override
  public synchronized Bundle getAppWidgetOptions(String caller, int id) {
    Widget w = widgets.get(id);
    return w == null ? Bundle.EMPTY : w.options.deepCopy();
  }

  @Override
  public synchronized void updateAppWidgetOptions(String caller, int id, Bundle options) {
    Widget w = widgets.get(id);
    if (w == null || w.info == null) return;
    w.options.putAll(options);
    send(new Intent(AppWidgetManager.ACTION_APPWIDGET_OPTIONS_CHANGED).putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        .putExtra(AppWidgetManager.EXTRA_APPWIDGET_OPTIONS, w.options.deepCopy()), w.info.provider);
  }

  @Override
  public int getMaxBitmapMemory() {
    DisplayMetrics screen = app().getResources().getDisplayMetrics();
    return 6 * screen.widthPixels * screen.heightPixels;
  }

  @Override
  public void updateAppWidgetIds(String caller, int[] ids, RemoteViews views) {
    update(ids, views, false);
  }

  @Override
  public void partiallyUpdateAppWidgetIds(String caller, int[] ids, RemoteViews views) {
    update(ids, views, true);
  }

  @Override
  public synchronized void updateAppWidgetProvider(ComponentName provider, RemoteViews views) {
    update(getAppWidgetIds(provider), views, false);
  }

  private synchronized void update(int[] ids, RemoteViews views, boolean partial) {
    if (ids == null) return;
    for (int id : ids) {
      Widget w = widgets.get(id);
      if (w == null || w.info == null) continue;
      if (partial && w.views != null) w.views.mergeRemoteViews(copy(views));
      else w.views = copy(views);
      // The bitmaps only: Android 17 counts icons for apps that target a later release.
      long used = w.views == null ? 0 : w.views.estimateMemoryUsage();
      if (used > getMaxBitmapMemory()) {
        w.views = null;
        throw new IllegalArgumentException("RemoteViews for widget update exceeds maximum bitmap memory usage (used: " + used
            + ", max: " + getMaxBitmapMemory() + ")");
      }
      w.updates++;
      w.lastUpdate = SystemClock.uptimeMillis();
      tell(w, VIEWS);
    }
  }

  /** The app goes on changing the views it passed: a parcel would have cut them off. */
  private static RemoteViews copy(RemoteViews views) {
    return views == null ? null : views.clone();
  }

  @Override
  public synchronized void notifyAppWidgetViewDataChanged(String caller, int[] ids, int viewId) {
    if (ids == null || viewId == VIEWS || viewId == PROVIDER) return;
    for (int id : ids) {
      Widget w = widgets.get(id);
      if (w != null) tell(w, viewId);
    }
  }

  /** A home screen that takes widgets is there in a live launch. A test run has none, and nobody to ask. */
  @Override
  public boolean isRequestPinAppWidgetSupported(String caller) {
    return !TestActivities.testRun();
  }

  @Override
  public boolean requestPinAppWidget(String caller, ComponentName name, Bundle extras, IntentSender result) {
    AppWidgetProviderInfo info = provider(name);
    if (info == null || !isRequestPinAppWidgetSupported(caller)) return false;
    if ((info.widgetCategory & AppWidgetProviderInfo.WIDGET_CATEGORY_HOME_SCREEN) == 0) return false;
    return WidgetScreen.requestPin(RuntimeEnvironment.getApplication(), info.provider, extras, result);
  }

  /** News for the widget's host, now if it listens and when it next does otherwise. The AppWidgetHost posts it on. */
  private void tell(Widget w, int kind) {
    long number = ++lastNews;
    w.news.put(kind, number);
    Listener host = hosts.get(w.hostId);
    if (host == null || host.callbacks == null) return;
    host.heard = number;
    try {
      switch (kind) {
        case VIEWS -> host.callbacks.updateAppWidget(w.id, copy(w.views));
        case PROVIDER -> host.callbacks.providerChanged(w.id, w.info.clone());
        default -> host.callbacks.viewDataChanged(w.id, kind);
      }
    } catch (RemoteException e) {
      host.callbacks = null;
    }
  }

  private void tellProvidersChanged() {
    for (Listener host : hosts.values()) {
      if (host.callbacks == null) continue;
      try {
        host.callbacks.providersChanged();
      } catch (RemoteException e) {
        host.callbacks = null;
      }
    }
  }

  /** The framework's own class, with this service: getService("appwidget") is Robolectric's, which answers nothing. */
  @Implements(value = AppWidgetManager.class, isInAndroidSdk = false)
  public static class ShadowSimAppWidgetManager {
    @RealObject private AppWidgetManager real;

    @Implementation
    protected void __constructor__(Context context, IAppWidgetService service) {
      Shadow.invokeConstructor(AppWidgetManager.class, real, ClassParameter.from(Context.class, context),
          ClassParameter.from(IAppWidgetService.class, SERVICE));
    }
  }

  @Implements(value = AppWidgetHost.class, isInAndroidSdk = false)
  public static class ShadowSimAppWidgetHost {
    @RealObject private AppWidgetHost real;

    @Implementation
    protected void __constructor__(Context context, int hostId, RemoteViews.InteractionHandler handler, Looper looper,
        Function<Context, IAppWidgetService> service) {
      ReflectionHelpers.setStaticField(AppWidgetHost.class, "sService", SERVICE);  // for deleteAllHosts, which is static
      Shadow.invokeConstructor(AppWidgetHost.class, real, ClassParameter.from(Context.class, context),
          ClassParameter.from(int.class, hostId), ClassParameter.from(RemoteViews.InteractionHandler.class, handler),
          ClassParameter.from(Looper.class, looper), ClassParameter.from(Function.class, (Function<Context, IAppWidgetService>) c -> SERVICE));
    }
  }

  /** The framework's own: Robolectric's inflates the views and leaves out the size, the clicks and the error view. */
  @Implements(AppWidgetHostView.class)
  public static class ShadowSimAppWidgetHostView extends ShadowViewGroup {}
}
