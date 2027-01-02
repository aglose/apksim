package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;

/** An optional simulated GPS, network and fused location source. No host location is read. */
final class Locations {
  static final String MANAGER = "Landroid/location/LocationManager;";
  private static final String CRITERIA = "Landroid/location/Criteria;";

  static final String LOCATION = "Landroid/location/Location;";
  private static final List<String> PHONE = List.of("gps", "network", "passive");
  private static final List<String> START_ENABLED = List.of("gps", "passive");
  private static final List<String> INJECTED = List.of("gps", "network", "passive", "fused");
  record Point(double latitude, double longitude, long time, long elapsed, long epoch, float speed, float bearing) {
    Obj location(Vm vm, String provider) {
      Obj value = vm.construct(LOCATION, "(Ljava/lang/String;)V", provider);
      vm.call(value, "setLatitude", "(D)V", Double.doubleToLongBits(latitude));
      vm.call(value, "setLongitude", "(D)V", Double.doubleToLongBits(longitude));
      vm.call(value, "setTime", "(J)V", time);
      vm.call(value, "setElapsedRealtimeNanos", "(J)V", elapsed);
      vm.call(value, "setAccuracy", "(F)V", Float.floatToIntBits(5));
      if (speed > 0) {
        vm.call(value, "setSpeed", "(F)V", Float.floatToIntBits(speed));
        vm.call(value, "setBearing", "(F)V", Float.floatToIntBits(bearing));
      }
      return value;
    }
  }
  private static final class Subscription {
    final String provider;
    final Object listener, executor;
    final Obj looper;
    final long interval;
    final double distance;
    final long expires;
    int remaining;
    Obj timer;
    Point last;
    volatile boolean cancelled;

    Subscription(String provider, Object listener, Object executor, Obj looper, long interval, double distance,
        int remaining, long expires) {
      this.provider = provider;
      this.listener = java.util.Objects.requireNonNull(listener);
      this.executor = executor;
      this.looper = looper;
      this.interval = interval;
      this.distance = distance;
      this.remaining = remaining;
      this.expires = expires;
    }

    void dispatch(Vm vm, Runnable deliver) {
      if (looper != null) vm.framework.loopers.post(looper, Tasks.of(deliver), 0);
      else Tasks.execute(vm, executor, deliver);
    }

    void send(Vm vm, Point fix) {
      Locations state = of(vm);
      synchronized (state.subscriptions) {
        if (cancelled || vm.framework.now() >= expires) return;
        if (last != null && last.epoch == fix.epoch &&
            (fix.elapsed - last.elapsed < interval * 1e6 || meters(fix, last) < distance)) return;
        last = fix;
      }
      dispatch(vm, () -> {
        synchronized (state.subscriptions) {
          // An old route can be cleared before its queued callback runs. Don't consume an update in that case.
          if (cancelled || fix.epoch != state.epoch || !allowed(vm) || vm.framework.now() >= expires) return;
          if (--remaining == 0) {
            state.subscriptions.remove(this);
            cancel(vm);
          }
        }
        vm.call(listener, "onLocationChanged", "(" + LOCATION + ")V", fix.location(vm, provider));
      });
    }

    void flush(Vm vm, int code) {
      // Every fix is submitted immediately. Queue the optional completion on the same executor.
      dispatch(vm, () -> {
        if (cancelled) return;
        if (vm.hasMethod(listener, "onFlushComplete", "(I)V")
            || listener instanceof Obj o && o.data instanceof Dynamic.Target t && t.matches("onFlushComplete(I)V"))
          vm.call(listener, "onFlushComplete", "(I)V", code);
      });
    }

    void cancel(Vm vm) {
      cancelled = true;
      if (timer != null) vm.framework.loopers.remove(vm.framework.loopers.mainExecutor(), timer);
    }
  }

  private record Current(String provider, Object cancel, Object executor, Object consumer) {
    void deliver(Vm vm, Point fix) {
      Tasks.execute(vm, executor, () -> {
        if (cancel != null && (int) vm.call(cancel, "isCanceled", "()Z") != 0) return;
        boolean available = fix != null && fix.epoch == of(vm).epoch && allowed(vm);
        vm.call(consumer, "accept", "(Ljava/lang/Object;)V", available ? fix.location(vm, provider) : null);
      });
    }
  }

  // getCurrentLocation waits for the first fix for up to 30 seconds on an enabled provider.
  private final List<Current> waiting = new java.util.ArrayList<>();
  private void complete(Vm vm, Point fix) {
    List<Current> ready;
    synchronized (waiting) {
      ready = List.copyOf(waiting);
      waiting.clear();
    }
    for (Current request : ready) request.deliver(vm, fix);
  }

  private final List<Subscription> subscriptions = new java.util.ArrayList<>();
  private volatile java.util.List<java.util.function.Consumer<Point>> observers;
  private volatile Point point;
  private long generation;
  private volatile boolean injected;
  private volatile long epoch; // Incremented by "none", including before the first fix.
  private static Locations of(Vm vm) { return vm.state(Locations.class, ignored -> new Locations()); }

  static Point current(Vm vm) { return of(vm).point; }

  static AutoCloseable observe(Vm vm, java.util.function.Consumer<Point> listener) {
    Locations state = of(vm);
    synchronized (state) {
      if (state.observers == null) state.observers = new java.util.concurrent.CopyOnWriteArrayList<>();
      state.observers.add(listener);
    }
    return () -> {
      synchronized (state) {
        if (state.observers != null) state.observers.remove(listener);
      }
    };
  }

  private void notifyObservers(Point fix) {
    var list = observers;
    if (list != null) for (var obs : list) obs.accept(fix);
  }
  // Hardware, provider availability and the last fix are distinct. Phones start with GPS on but no fix.
  static boolean configured(Vm vm) { return !vm.framework.tv || of(vm).injected; }
  static boolean enabled(Vm vm) { return configured(vm) && (of(vm).epoch == 0 || of(vm).point != null); }
  private List<String> providers(Vm vm, boolean enabledOnly) {
    if (enabledOnly && !enabled(vm)) return List.of();
    return injected ? INJECTED : enabledOnly ? START_ENABLED : PHONE;
  }
  static boolean provider(Vm vm, Object provider) {
    return provider != null && configured(vm) && of(vm).providers(vm, true).contains(provider);
  }

  // Authentic Android provider properties: GPS uses satellites with full motion telemetry; network uses network without bearing/speed.
  private static Obj descriptor(Vm vm, String name, boolean propertiesOnly) {
    int gps = name.equals("gps") ? 1 : 0;
    int net = name.equals("network") ? 1 : 0;
    int altitude = name.equals("passive") ? 0 : 1;
    int power = gps == 1 ? 3 : 1, accuracy = gps == 1 ? 1 : 2;
    Obj properties = name.equals("fused") ? null : Beans.make(vm, "Landroid/location/provider/ProviderProperties;",
        "networkRequirement", net, "satelliteRequirement", gps, "cellRequirement", 0, "monetaryCost", 0,
        "altitudeSupport", altitude, "speedSupport", gps, "bearingSupport", gps, "powerUsage", power, "accuracy", accuracy);
    if (propertiesOnly) return properties;
    return Beans.make(vm, "Landroid/location/LocationProvider;", "name", name, "properties", properties,
        "requiresNetwork", net, "requiresSatellite", gps, "requiresCell", 0, "monetaryCost", 0,
        "supportsAltitude", altitude, "supportsSpeed", gps, "supportsBearing", gps, "powerRequirement", power, "accuracy", accuracy);
  }

  private static double meters(Point a, Point b) {
    double x = Math.sin(Math.toRadians(a.latitude - b.latitude) / 2);
    double y = Math.sin(Math.toRadians(a.longitude - b.longitude) / 2);
    double h = x*x + Math.cos(Math.toRadians(a.latitude)) * Math.cos(Math.toRadians(b.latitude)) * y*y;
    return 12_742_000 * Math.asin(Math.min(1, Math.sqrt(h)));
  }

  static String command(Vm vm, String args) {
    Locations state = of(vm);
    Point at = state.point;
    if (args.isEmpty()) return at == null ? "none" : String.format(java.util.Locale.ROOT, "%.6f, %.6f", at.latitude, at.longitude);
    if (args.equals("none")) {
      state.generation++;
      state.point = null;
      state.epoch++;
      state.complete(vm, null);
      state.notifyObservers(null);
      return "ok";
    }
    String[] parts = args.split("[,\\s]+", -1);
    try {
      double speed = switch (args) { case "walk" -> 1.4; case "run" -> 3; case "bike" -> 6; case "drive" -> 30; default -> 0; };
      if (speed == 0 && parts.length != 2) throw new NumberFormatException();
      double lat = speed == 0 ? Double.parseDouble(parts[0]) : 37.3349;
      double lng = speed == 0 ? Double.parseDouble(parts[1]) : -122.0090;
      if (!(Math.abs(lat) <= 90 && Math.abs(lng) <= 180)) throw new NumberFormatException();
      state.injected = true;
      // The first fix defines the route origin, even if the clock ticks during dispatch.
      long start = vm.framework.now();
      state.fix(vm, ++state.generation, lat, lng, speed, start, start);
      return "ok";
    } catch (NumberFormatException bad) { return "error: location LAT LNG | walk | run | bike | drive | none"; }
  }

  private void fix(Vm vm, long current, double lat, double lng, double speed, long start, long now) {
    if (generation != current) return;
    double radius = speed == 0 ? 0 : speed == 30 ? 4000 : 800;
    double angle = radius == 0 ? 0 : speed * (now - start) / (1000 * radius);
    Point next = new Point(lat + radius * Math.cos(angle) / 111320,
        lng + radius * Math.sin(angle) / (111320 * Math.cos(Math.toRadians(lat))), vm.currentTimeMillis(), now * 1_000_000,
        epoch, (float) speed, speed == 0 ? 0 : (float) (90 + Math.toDegrees(angle)) % 360);
    point = next;
    notifyObservers(next);
    List<Subscription> snapshot;
    synchronized (subscriptions) { snapshot = java.util.List.copyOf(subscriptions); }
    complete(vm, next);
    for (Subscription sub : snapshot) sub.send(vm, next);
    vm.framework.loopers.postMain(() -> fix(vm, current, lat, lng, speed, start, vm.framework.now()), 1000);
  }

  private static Subscription subscription(Vm vm, String method, String provider, Object[] a) {
    if (method.contains("LocationRequest;")) {
      if (!(a[1] instanceof Obj options)) throw new Vm.Thrown(new IllegalArgumentException("missing request"));
      long interval = (long) Beans.value(options, "intervalMillis", "J");
      long min = (long) Beans.value(options, "minUpdateIntervalMillis", "J");
      long duration = (long) Beans.value(options, "durationMillis", "J");
      long now = vm.framework.now();
      return new Subscription(provider, a[3], a[2], null, min < 0 ? interval : Math.min(min, interval),
          Float.intBitsToFloat((int) Beans.value(options, "minUpdateDistanceMeters", "F")),
          (int) Beans.value(options, "maxUpdates", "I"), duration >= Long.MAX_VALUE - now ? Long.MAX_VALUE : now + duration);
    }
    Obj looper = method.contains("Landroid/os/Looper;") ? (Obj) a[a.length-1] : null;
    if (method.startsWith("requestSingleUpdate("))
      return new Subscription(provider, a[1], null, looper, 0, 0, 1, Long.MAX_VALUE);
    boolean executor = method.contains("Ljava/util/concurrent/Executor;");
    return new Subscription(provider, a[executor ? 4 : 3], executor ? a[3] : null, looper,
        Math.max(0, (long) a[1]), Float.intBitsToFloat((int) a[2]), Integer.MAX_VALUE, Long.MAX_VALUE);
  }

  private void register(Vm vm, Subscription request) {
    synchronized (subscriptions) {
      remove(vm, request.listener, request.provider);
      subscriptions.add(request);
      if (request.expires == Long.MAX_VALUE) return;
      request.timer = Tasks.of(() -> {
        synchronized (subscriptions) {
          request.cancelled = true;
          subscriptions.remove(request);
        }
      });
      vm.framework.loopers.post(vm.framework.loopers.mainExecutor(), request.timer, request.expires - vm.framework.now());
    }
  }

  private void remove(Vm vm, Object listener, String provider) {
    synchronized (subscriptions) {
      subscriptions.removeIf(sub -> {
        if (sub.listener != listener || provider != null && !sub.provider.equals(provider)) return false;
        sub.cancel(vm);
        return true;
      });
    }
  }

  static Object call(Vm vm, String method, Obj self, Object[] a) {
    int open = method.indexOf('(');
    boolean byCriteria = method.contains(CRITERIA);
    Locations state = of(vm);
    String name = method.substring(0, open);
    if (name.equals("removeUpdates") && method.contains("LocationListener;")) {
      state.remove(vm, a[0], null);
      return null;
    }
    if (configured(vm)) {
      Point fix = state.point;
      List<String> providers = state.providers(vm, false);
      switch (name) {
        case "isLocationEnabled" -> { return enabled(vm) ? 1 : 0; }
        case "getGnssCapabilities" -> { return Beans.make(vm, "Landroid/location/GnssCapabilities;"); }
        case "hasProvider", "isProviderEnabled" -> {
          return a[0] != null && state.providers(vm, name.equals("isProviderEnabled")).contains(a[0]) ? 1 : 0;
        }
        case "getAllProviders", "getProviders" -> {
          return new java.util.ArrayList<>(state.providers(vm, a.length != 0 && (int) a[a.length-1] != 0));
        }
        case "getBestProvider" -> { return enabled(vm) || (int) a[1] == 0 ? "gps" : null; }
        case "getProvider", "getProviderProperties" -> {
          return a[0] != null && providers.contains(a[0]) ? descriptor(vm, (String) a[0], name.equals("getProviderProperties")) : null;
        }
        case "getLastKnownLocation" -> {
          permitted(vm);
          return provider(vm, a[0]) && fix != null ? fix.location(vm, (String) a[0]) : null;
        }
        case "getCurrentLocation" -> {
          permitted(vm);
          if (a[0] == null || !providers.contains(a[0])) throw new Vm.Thrown(new IllegalArgumentException("unknown provider"));
          long timeout = 30_000;
          if (method.contains("LocationRequest;")) {
            if (!(a[1] instanceof Obj options)) throw new Vm.Thrown(new IllegalArgumentException("missing request"));
            timeout = Math.min(timeout, (long) Beans.value(options, "durationMillis", "J"));
          }
          Current request = new Current((String) a[0], a[a.length - 3], a[a.length - 2], a[a.length - 1]);
          synchronized (state.waiting) {
            fix = state.point;
            if (fix == null && provider(vm, a[0])) {
              state.waiting.add(request);
              vm.framework.loopers.postMain(() -> {
                synchronized (state.waiting) {
                  if (!state.waiting.removeIf(pending -> pending == request)) return;
                }
                request.deliver(vm, null);
              }, timeout);
              return null;
            }
          }
          request.deliver(vm, fix);
          return null;
        }
        case "requestLocationUpdates", "requestSingleUpdate" -> {
          permitted(vm);
          if (!method.contains("LocationListener;") || byCriteria || !method.startsWith("(Ljava/lang/String;", open))
            throw new UnsupportedOperationException(MANAGER + "." + method);
          if (a[0] == null || !providers.contains(a[0])) throw new Vm.Thrown(new IllegalArgumentException("unknown provider"));
          Subscription request = subscription(vm, method, (String) a[0], a);
          state.register(vm, request);
          if (fix != null) request.send(vm, fix);
          return null;
        }
        case "requestFlush" -> {
          Subscription found = null;
          synchronized (state.subscriptions) {
            for (Subscription sub : state.subscriptions)
              if (sub.listener == a[1] && sub.provider.equals(a[0]) && sub.expires > vm.framework.now()) found = sub;
          }
          if (found != null) {
            found.flush(vm, (int) a[2]);
            return null;
          }
        }
      }
    }
    switch (name) {
      case "requestLocationUpdates", "requestSingleUpdate", "getCurrentLocation" -> {
        if (a[0] == null) throw new Vm.Thrown(new IllegalArgumentException(byCriteria ? "invalid null criteria" : "invalid null provider"));
        permitted(vm);
        if (byCriteria) throw new Vm.Thrown(new IllegalArgumentException("no providers found for criteria"));
        throw new Vm.Thrown(new IllegalArgumentException("provider \"" + a[0] + "\" does not exist"));
      }
      case "requestFlush" -> throw new Vm.Thrown(new IllegalArgumentException("unregistered listener cannot be flushed"));
      case "sendExtraCommand" -> { permitted(vm); return 0; }
      // The system would watch the place; with location off it never reports one.
      case "addProximityAlert" -> { permitted(vm); return null; }
      case "removeProximityAlert" -> { return null; }
      case "addTestProvider", "removeTestProvider", "setTestProviderEnabled", "setTestProviderLocation" ->
          throw new Vm.Thrown(new SecurityException(vm.framework.context.pkg + " from uid " + Processes.UID + " not allowed to perform MOCK_LOCATION"));
      default -> { return Platform.MISSING; }
    }
  }

  private static boolean allowed(Vm vm) {
    var context = vm.framework.context;
    return context.permission("android.permission.ACCESS_FINE_LOCATION") == 0 || context.permission("android.permission.ACCESS_COARSE_LOCATION") == 0;
  }

  private static void permitted(Vm vm) {
    if (!allowed(vm))
      throw new Vm.Thrown(new SecurityException("uid " + Processes.UID + " does not have android.permission.ACCESS_COARSE_LOCATION or android.permission.ACCESS_FINE_LOCATION."));
  }
}
