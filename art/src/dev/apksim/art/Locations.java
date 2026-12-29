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
  record Point(double latitude, double longitude, long time, long elapsed, long epoch) {
    Obj location(Vm vm, String provider) {
      Obj value = vm.construct(LOCATION, "(Ljava/lang/String;)V", provider);
      vm.call(value, "setLatitude", "(D)V", Double.doubleToLongBits(latitude));
      vm.call(value, "setLongitude", "(D)V", Double.doubleToLongBits(longitude));
      vm.call(value, "setTime", "(J)V", time);
      vm.call(value, "setElapsedRealtimeNanos", "(J)V", elapsed);
      vm.call(value, "setAccuracy", "(F)V", Float.floatToIntBits(5));
      return value;
    }
  }
  private static final class Subscription {
    final String provider;
    final Object listener, executor;
    final Obj looper;
    final long interval;
    final double distance;
    final boolean single;
    Point last;
    volatile boolean cancelled;
    Subscription(String provider, Object listener, Object executor, Obj looper, long interval, double distance, boolean single) {
      this.provider = provider;
      this.listener = java.util.Objects.requireNonNull(listener);
      this.executor = executor;
      this.looper = looper;
      this.interval = interval;
      this.distance = distance;
      this.single = single;
    }

    synchronized void send(Vm vm, Point fix) {
      if (last != null && last.epoch == fix.epoch && (single || fix.elapsed - last.elapsed < interval * 1e6 || meters(fix, last) < distance)) return;
      last = fix;
      Runnable deliver = () -> {
        if (fix.epoch != of(vm).epoch) return;
        if (single) synchronized (of(vm).subscriptions) { of(vm).subscriptions.remove(this); }
        if (!cancelled && allowed(vm)) vm.call(listener, "onLocationChanged", "(" + LOCATION + ")V", fix.location(vm, provider));
      };
      if (looper != null) vm.framework.loopers.post(looper, Tasks.of(deliver), 0);
      else Tasks.execute(vm, executor, deliver);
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

  // Match the default runtime's ShadowLocationManager descriptors, including GPS's network requirement.
  private static Obj descriptor(Vm vm, String name, boolean propertiesOnly) {
    int gps = name.equals("gps") ? 1 : 0;
    int motion = name.equals("passive") ? 0 : 1;
    int power = gps == 1 ? 3 : 1, accuracy = gps == 1 ? 1 : 2;
    Obj properties = name.equals("fused") ? null : Beans.make(vm, "Landroid/location/provider/ProviderProperties;",
        "networkRequirement", gps, "satelliteRequirement", gps, "cellRequirement", 0, "monetaryCost", 0,
        "altitudeSupport", motion, "speedSupport", motion, "bearingSupport", motion, "powerUsage", power, "accuracy", accuracy);
    if (propertiesOnly) return properties;
    return Beans.make(vm, "Landroid/location/LocationProvider;", "name", name, "properties", properties,
        "requiresNetwork", gps, "requiresSatellite", gps, "requiresCell", 0, "monetaryCost", 0,
        "supportsAltitude", motion, "supportsSpeed", motion, "supportsBearing", motion, "powerRequirement", power, "accuracy", accuracy);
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
      double speed = switch (args) { case "run" -> 3; case "bike" -> 6; case "drive" -> 30; default -> 0; };
      if (speed == 0 && parts.length != 2) throw new NumberFormatException();
      double lat = speed == 0 ? Double.parseDouble(parts[0]) : 37.3349;
      double lng = speed == 0 ? Double.parseDouble(parts[1]) : -122.0090;
      if (!(Math.abs(lat) <= 90 && Math.abs(lng) <= 180)) throw new NumberFormatException();
      state.injected = true;
      state.fix(vm, ++state.generation, lat, lng, speed, vm.framework.now());
      return "ok";
    } catch (NumberFormatException bad) { return "error: location LAT LNG | run | bike | drive | none"; }
  }

  private void fix(Vm vm, long current, double lat, double lng, double speed, long start) {
    if (generation != current) return;
    long now = vm.framework.now();
    double radius = speed == 0 ? 0 : speed == 30 ? 4000 : 800;
    double angle = radius == 0 ? 0 : speed * (now - start) / (1000 * radius);
    Point next = new Point(lat + radius * Math.cos(angle) / 111320,
        lng + radius * Math.sin(angle) / (111320 * Math.cos(Math.toRadians(lat))), System.currentTimeMillis(), now * 1_000_000, epoch);
    point = next;
    notifyObservers(next);
    List<Subscription> snapshot;
    synchronized (subscriptions) { snapshot = java.util.List.copyOf(subscriptions); }
    complete(vm, next);
    for (Subscription sub : snapshot) sub.send(vm, next);
    vm.framework.loopers.postMain(() -> fix(vm, current, lat, lng, speed, start), 1000);
  }

  private void remove(Object listener, String provider) {
    synchronized (subscriptions) {
      subscriptions.removeIf(sub -> {
        if (sub.listener != listener || provider != null && !sub.provider.equals(provider)) return false;
        sub.cancelled = true;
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
      state.remove(a[0], null);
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
              }, 30_000);
              return null;
            }
          }
          request.deliver(vm, fix);
          return null;
        }
        case "requestLocationUpdates", "requestSingleUpdate" -> {
          permitted(vm);
          if (!method.contains("LocationListener;") || byCriteria || method.contains("LocationRequest;"))
            throw new UnsupportedOperationException(MANAGER + "." + method);
          if (a[0] == null || !providers.contains(a[0])) throw new Vm.Thrown(new IllegalArgumentException("unknown provider"));
          boolean once = name.equals("requestSingleUpdate");
          boolean executor = method.contains("Ljava/util/concurrent/Executor;");
          Object listener = a[once ? 1 : executor ? 4 : 3];
          Obj looper = method.contains("Landroid/os/Looper;") ? (Obj) a[a.length-1] : null;
          Subscription request = new Subscription((String) a[0], listener, executor ? a[3] : null, looper,
              once ? 0 : Math.max(0, (long) a[1]), once ? 0 : Float.intBitsToFloat((int) a[2]), once);
          state.remove(listener, request.provider);
          synchronized (state.subscriptions) { state.subscriptions.add(request); }
          if (fix != null) request.send(vm, fix);
          return null;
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
