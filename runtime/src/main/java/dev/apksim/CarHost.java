package dev.apksim;

import android.app.Application;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.graphics.Rect;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.os.RemoteException;
import android.text.TextUtils;
import android.view.Surface;
import android.widget.Toast;
import java.util.function.Consumer;

/**
 * A car's end of a session with a Car App Library app (Android Auto's, or the templates host of Android Automotive OS):
 * binds the app's CarAppService, goes through the handshake and the session's lifecycle, and asks for the template of the
 * screen on top whenever the app says it changed. {@link CarWire} is the language; {@link CarScreen} draws. Main thread,
 * except the binders, which the app may call from any.
 */
final class CarHost {
  static final String SERVICE = "androidx.car.app.CarAppService";
  static final String NAVIGATE = "androidx.car.app.action.NAVIGATE";

  /** Who draws. All on the main thread. */
  interface Screen {
    void template(CarWire.Node template);

    void failed(String why);

    /** The app ended its session (CarContext.finishCarApp). */
    void finished();

    /** The app asks for what is the car's: navigation to a place, or a phone call. */
    void carApp(String title, String detail);

    void toast(CharSequence text, boolean isLong);

    void alert(CarWire.Node alert);

    void dismissAlert(int id);
  }

  // The library's AIDL. ICarApp, then IAppManager.
  private static final int APP_CREATE = 2, APP_START = 3, APP_RESUME = 4, APP_PAUSE = 5, APP_STOP = 6, NEW_INTENT = 7, CONFIGURATION = 8,
      GET_MANAGER = 9, APP_INFO = 10, HANDSHAKE = 11;
  private static final int GET_TEMPLATE = 2, BACK_PRESSED = 3;
  private static final int SURFACE_AVAILABLE = 2, VISIBLE_AREA = 3, STABLE_AREA = 4, SURFACE_DESTROYED = 5, SCROLL = 6, SURFACE_CLICK = 9;

  private final Application app;
  private final ComponentName service;
  private final Screen screen;
  private final Handler main = new Handler(Looper.getMainLooper());
  private final Binder carHost, appHost, constraintHost, navigationHost, hardwareHost;
  private IBinder carApp, appManager, navigationManager;
  private boolean asking, askAgain, stopped;
  /** The session was made; and what its screen is: on the display, and in front. */
  private boolean created, shown, resumed;
  int templates;
  /** How many screens the app has on its stack, the one whose template came last included. */
  int screens;

  /** The map's callback, when the app draws one, and what it was told. */
  private IBinder map;
  private Surface surface;
  private int width, height, dpi;

  private final ServiceConnection connection = new ServiceConnection() {
    @Override
    public void onServiceConnected(ComponentName name, IBinder binder) {
      if (stopped) return;
      carApp = binder;
      begin();
    }

    @Override
    public void onServiceDisconnected(ComponentName name) {
      if (!stopped) screen.failed("the car app service stopped");
    }

    @Override
    public void onNullBinding(ComponentName name) {
      screen.failed("the car app service returned no binder");
    }
  };

  CarHost(Application app, ComponentName service, Screen screen) {
    this.app = app;
    this.service = service;
    this.screen = screen;
    appHost = new Host("IAppHost", this::appHost);
    constraintHost = new Host("constraints.IConstraintHost", CarHost::constraints);
    navigationHost = new Host("navigation.INavigationHost", (code, data, reply) -> code <= 4);  // what a cluster or a phone shows of the trip
    hardwareHost = new Host("hardware.ICarHardwareHost", (code, data, reply) -> true);  // asked, and never answered: a car without the sensors
    carHost = new Host("ICarHost", this::carHost);
  }

  /** One of the host's interfaces. */
  private static final class Host extends Binder {
    interface Calls {
      /** False for a call it does not know. What the reply needs after "no exception" is written here. */
      boolean call(int code, Parcel data, Parcel reply) throws RemoteException;
    }

    private final String name;
    private final Calls calls;

    Host(String name, Calls calls) {
      this.name = "androidx.car.app." + name;
      this.calls = calls;
      attachInterface(null, this.name);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code < FIRST_CALL_TRANSACTION || code > LAST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
      data.enforceInterface(name);
      if (reply == null) return calls.call(code, data, Parcel.obtain());
      reply.writeNoException();
      return calls.call(code, data, reply);
    }
  }

  // The session

  void start() {
    if (!app.bindService(new Intent(SERVICE).setComponent(service), connection, Context.BIND_AUTO_CREATE)) {
      screen.failed("the car app service could not be bound");
    }
  }

  private void begin() {
    call(carApp, "getAppInfo", APP_INFO, info -> {
      // The newest level the app knows: a car's host is as new as its app, or newer.
      int level = info instanceof CarWire.Node n ? n.integer("mLatestCarAppApiLevel", 1) : 1;
      // The app's own package: a host in the app's own process passes any HostValidator, which knows the released hosts by signature.
      Bundle handshake = CarWire.object("HandshakeInfo", "mHostPackageName", app.getPackageName(), "mHostCarAppApiLevel", level);
      call(carApp, "onHandshakeCompleted", HANDSHAKE, ignored -> create(), handshake);
    });
  }

  private void create() {
    call(carApp, "onAppCreate", APP_CREATE, ignored -> {}, carHost, new Intent(SERVICE).setComponent(service), app.getResources().getConfiguration());
    created = true;
    if (shown) call(carApp, "onAppStart", APP_START, ignored -> {});
    if (resumed) call(carApp, "onAppResume", APP_RESUME, ignored -> {});
    call(carApp, "getManager", GET_MANAGER, manager -> {
      appManager = (IBinder) manager;
      ask();
    }, "app");
  }

  /** The screen is on the display, or behind another: the app's session starts and stops with it. */
  void shown(boolean now) {
    if (shown == now) return;
    shown = now;
    if (created && !stopped) call(carApp, now ? "onAppStart" : "onAppStop", now ? APP_START : APP_STOP, ignored -> {});
  }

  void resumed(boolean now) {
    if (resumed == now) return;
    resumed = now;
    if (created && !stopped) call(carApp, now ? "onAppResume" : "onAppPause", now ? APP_RESUME : APP_PAUSE, ignored -> {});
  }

  void configurationChanged(android.content.res.Configuration configuration) {
    if (carApp != null && !stopped) call(carApp, "onConfigurationChanged", CONFIGURATION, ignored -> ask(), configuration);
  }

  void stop() {
    if (stopped) return;
    if (carApp != null) surfaceGone();
    resumed(false);
    shown(false);
    stopped = true;
    app.unbindService(connection);
  }

  /** Asks for the top screen's template. One question at a time: what changes meanwhile is one more question after it. */
  private void ask() {
    if (stopped || appManager == null) return;
    if (asking) {
      askAgain = true;
      return;
    }
    asking = true;
    call(appManager, "getTemplate", GET_TEMPLATE, wrapper -> {
      asking = false;
      templates++;
      if (wrapper instanceof CarWire.Node w && w.node("mTemplate") != null) {
        screens = w.nodes("mTemplateInfoForScreenStack").size();
        screen.template(w.node("mTemplate"));
      } else screen.failed("the app sent no template");
      if (askAgain) {
        askAgain = false;
        ask();
      }
    });
  }

  void back() {
    if (appManager != null) call(appManager, "onBackPressed", BACK_PRESSED, ignored -> {});
  }

  /** A delegate's call: a click, a toggle, a text, a selection. */
  void send(CarWire.Node delegate, int method, Object... args) {
    IBinder to = delegate == null ? null : delegate.binder();
    if (to != null) call(to, delegate.kind(), method, ignored -> {}, args);
  }

  /** The items of a SectionedItemTemplate's section, which stay with the app until they are asked for. */
  void items(CarWire.Node list, Consumer<Object> then) {
    int size = list.integer("_size", 0);
    if (size <= 0) then.accept(java.util.List.of());
    else call(list.binder(), "requestItemRange", 2, then, 0, size - 1);
  }

  /** The app's answer comes on whichever thread; it is acted on here on the main one. A failure is the session's end. */
  private void call(IBinder to, String what, int method, Consumer<Object> then, Object... args) {
    if (stopped) return;  // its session is over: not a late alert's time running out, nor a touch still on its way
    Object[] all = java.util.Arrays.copyOf(args, args.length + 1);
    all[args.length] = new CarWire.Done(value -> main.post(() -> {
      if (!stopped) then.accept(value);
    }), why -> {
      if (!stopped) said(what, why);  // now: a screen that threw is about to end the app
      main.post(() -> fail(what, why));
    });
    try {
      CarWire.call(to, method, all);
    } catch (RemoteException e) {
      said(what, e.toString());
      fail(what, e.toString());
    }
  }

  private static void said(String what, String why) {
    System.err.println("[apksim] car: " + what + " failed: " + why);
  }

  private void fail(String what, String why) {
    asking = false;
    if (stopped) return;
    screen.failed(what + ": " + why.lines().findFirst().orElse(""));
  }

  // The map: the app draws it itself, on a surface of the host's behind the template

  void surface(Surface surface, int width, int height, int dpi) {
    surfaceGone();
    this.surface = surface;
    this.width = width;
    this.height = height;
    this.dpi = dpi;
    surfaceHere();
  }

  void surfaceGone() {
    if (surface != null && map != null) call(map, "onSurfaceDestroyed", SURFACE_DESTROYED, ignored -> {}, container());
    surface = null;
  }

  private void surfaceHere() {
    if (surface == null || map == null || stopped) return;
    call(map, "onSurfaceAvailable", SURFACE_AVAILABLE, ignored -> {}, container());
    if (visible != null) tellAreas();
  }

  private Bundle container() {
    return CarWire.object("SurfaceContainer", "mSurface", surface, "mWidth", width, "mHeight", height, "mDpi", dpi);
  }

  private Rect visible;

  /** The part of the map that the template leaves uncovered. */
  void visibleArea(Rect area) {
    if (area.equals(visible)) return;
    visible = new Rect(area);
    if (surface != null && map != null) tellAreas();
  }

  private void tellAreas() {
    call(map, "onVisibleAreaChanged", VISIBLE_AREA, ignored -> {}, visible);
    call(map, "onStableAreaChanged", STABLE_AREA, ignored -> {}, visible);
  }

  boolean drawsMap() {
    return map != null;
  }

  void mapClick(float x, float y) {
    toMap(SURFACE_CLICK, x, y);
  }

  void mapScroll(float dx, float dy) {
    toMap(SCROLL, dx, dy);
  }

  private void toMap(int method, float x, float y) {
    if (map == null || stopped) return;
    try {
      CarWire.call(map, method, x, y);
    } catch (RemoteException e) {
      fail("the map", e.toString());
    }
  }

  // The host's side: what the app calls

  private boolean carHost(int code, Parcel data, Parcel reply) {
    switch (code) {
      case 2 -> {
        Intent intent = data.readTypedObject(Intent.CREATOR);
        main.post(() -> startCarApp(intent));
      }
      case 3 -> {
        String which = data.readString();
        reply.writeStrongBinder(switch (which == null ? "" : which) {
          case "app" -> appHost;
          case "constraints" -> constraintHost;
          case "navigation" -> navigationHost;
          case "hardware" -> hardwareHost;
          default -> null;  // the library tells the app that the host lacks it
        });
      }
      case 4 -> main.post(screen::finished);
      default -> {
        return false;
      }
    }
    return true;
  }

  private boolean appHost(int code, Parcel data, Parcel reply) {
    switch (code) {
      case 2 -> main.post(this::ask);
      case 3 -> {
        CharSequence text = data.readInt() == 0 ? "" : TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(data);
        int length = data.readInt();
        main.post(() -> {
          Toast.makeText(app, text, length).show();  // for what reports an app's toasts; the car's own is drawn
          screen.toast(text, length == Toast.LENGTH_LONG);
        });
      }
      case 4 -> {
        IBinder callback = data.readStrongBinder();
        main.post(() -> {
          map = callback;
          surfaceHere();
        });
      }
      case 5 -> {}  // sendLocation: for a host that asked for it, to centre its own map
      case 6 -> {
        if (CarWire.readBundleable(data) instanceof CarWire.Node alert) main.post(() -> screen.alert(alert));
      }
      case 7 -> {
        int id = data.readInt();
        main.post(() -> screen.dismissAlert(id));
      }
      case 8 -> {
        System.err.println("[apksim] car: the car's microphone is not simulated (CarAudioRecord)");
        reply.writeInt(0);
      }
      default -> {
        return false;
      }
    }
    return true;
  }

  /** ConstraintManager: how much of a template the car shows. The library's own defaults, which are the strictest cars'. */
  private static boolean constraints(int code, Parcel data, Parcel reply) {
    switch (code) {
      case 2 -> reply.writeInt(switch (data.readInt()) {
        case 3 -> 3;  // routes
        case 4 -> 4;  // a pane's rows
        default -> 6;  // a list, a grid, places
      });
      case 3 -> reply.writeInt(1);
      default -> {
        return false;
      }
    }
    return true;
  }

  /** CarContext.startCarApp. The car's own navigation and phone apps are not here, so the screen says what they were asked. */
  private void startCarApp(Intent intent) {
    String action = intent.getAction(), scheme = intent.getScheme();
    if (service.equals(intent.getComponent()) || SERVICE.equals(action) && app.getPackageName().equals(intent.getPackage())) {
      call(carApp, "onNewIntent", NEW_INTENT, ignored -> {}, intent);
    } else if (NAVIGATE.equals(action) || "geo".equals(scheme)) {
      screen.carApp("Navigation", destination(intent.getData()));
    } else if (Intent.ACTION_DIAL.equals(action) || Intent.ACTION_CALL.equals(action)) {
      screen.carApp("Phone", intent.getData() == null ? "" : intent.getData().getSchemeSpecificPart());
    } else {
      try {
        app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      } catch (android.content.ActivityNotFoundException e) {
        System.err.println("[apksim] car: startCarApp: " + e.getMessage());
      }
    }
  }

  /** A geo: address's place: its query, or its coordinates. */
  static String destination(android.net.Uri geo) {
    if (geo == null) return "";
    String text = geo.getEncodedSchemeSpecificPart();
    int query = text.indexOf('?');
    if (query >= 0) {
      for (String part : text.substring(query + 1).split("&")) if (part.startsWith("q=")) return android.net.Uri.decode(part.substring(2).replace('+', ' '));
      text = text.substring(0, query);
    }
    return android.net.Uri.decode(text);
  }
}
