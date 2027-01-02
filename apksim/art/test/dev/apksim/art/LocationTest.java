package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;

/** The injected coordinates must reach a permitted app. A previous route cannot restart after location none. */
public final class LocationTest {
  private static final String LAST = "(Ljava/lang/String;)" + Locations.LOCATION;
  private static final String LISTENER = "Landroid/location/LocationListener;";
  private static final String REQUEST = "Landroid/location/LocationRequest;";
  private static final String BUILDER = "Landroid/location/LocationRequest$Builder;";
  private static final String UPDATES = "(Ljava/lang/String;" + REQUEST + "Ljava/util/concurrent/Executor;" + LISTENER + ")V";
  private static final String FLUSH = "(Ljava/lang/String;" + LISTENER + "I)V";
  private static long clock = 3000;

  private static void check(boolean ok) { if (!ok) throw new AssertionError(); }

  public static void main(String[] args) throws Exception {
    var manifest = Apk.read(Path.of("testapks/keyboard-fixture/keyboard-fixture.apk")).manifest();
    manifest.startTag("uses-permission", Map.of("android:name", "android.permission.ACCESS_FINE_LOCATION"));
    manifest.endTag("uses-permission");
    Vm vm = new Vm(List.of(), manifest.packageName());
    Framework app = vm.framework;
    app.manifest = manifest;
    app.clock = () -> clock;
    app.launch("Landroid/app/Activity;");
    Object service = vm.call(app.app, "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", "location");
    check(app.command("location 91,30").startsWith("error"));
    check(app.command("location").equals("none"));
    check(vm.call(service, "isLocationEnabled", "()Z").equals(1));
    check(vm.call(service, "getAllProviders", "()Ljava/util/List;").equals(List.of("gps", "network", "passive")));
    check(vm.call(service, "getProviders", "(Z)Ljava/util/List;", 1).equals(List.of("gps", "passive")));
    String properties = "(Ljava/lang/String;)Landroid/location/provider/ProviderProperties;";
    Object gps = vm.call(service, "getProviderProperties", properties, "gps");
    check(vm.call(gps, "hasSatelliteRequirement", "()Z").equals(1));
    check(vm.call(gps, "getPowerUsage", "()I").equals(3));
    Object network = vm.call(service, "getProviderProperties", properties, "network");
    check(vm.call(network, "hasSatelliteRequirement", "()Z").equals(0));
    check(vm.call(network, "getAccuracy", "()I").equals(2));
    Object gnss = vm.call(service, "getGnssCapabilities", "()Landroid/location/GnssCapabilities;");
    check(vm.call(gnss, "hasMeasurements", "()Z").equals(0));
    try {
      vm.call(service, "getLastKnownLocation", LAST, "gps");
      throw new AssertionError("no permission");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof SecurityException)) throw e;
    }
    app.context.permissions.installGrants();
    check(vm.call(service, "getLastKnownLocation", LAST, "gps") == null);
    int[] count = {0};
    Obj listener = new Obj(LISTENER);
    listener.data = new Dynamic.Target() {
      public boolean matches(String method) { return method.equals("onLocationChanged(" + Locations.LOCATION + ")V"); }
      public Object call(Vm guest, String key, Object[] words) {
        count[0]++;
        return null;
      }
    };
    vm.call(service, "requestLocationUpdates", "(Ljava/lang/String;JF" + LISTENER + ")V", "gps", 0L, 0, listener);
    app.tick();
    check(count[0] == 0);
    var received = new java.util.ArrayList<Object>();
    Obj consumer = new Obj("Ljava/util/function/Consumer;");
    consumer.data = new Dynamic.Target() {
      public boolean matches(String method) { return method.equals("accept(Ljava/lang/Object;)V"); }
      public Object call(Vm guest, String key, Object[] words) {
        received.add(Vm.ref(words[1]));
        return null;
      }
    };
    Obj builder = vm.construct(BUILDER, "(J)V", 0L);
    vm.call(builder, "setDurationMillis", "(J)" + BUILDER, 250L);
    vm.call(service, "getCurrentLocation", "(Ljava/lang/String;" + REQUEST +
        "Landroid/os/CancellationSignal;Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V",
        "gps", vm.call(builder, "build", "()" + REQUEST), null, null, consumer);
    clock += 249;
    app.tick();
    check(received.isEmpty());
    clock++;
    app.tick();
    check(received.size() == 1 && received.remove(0) == null);
    String current = "(Ljava/lang/String;Landroid/os/CancellationSignal;Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V";
    vm.call(service, "getCurrentLocation", current, "gps", null, null, consumer);
    app.tick();
    check(received.isEmpty());
    clock += 30_000;
    app.tick();
    check(received.size() == 1 && received.get(0) == null);
    vm.call(service, "getCurrentLocation", current, "gps", null, null, consumer);
    check(app.command("location 51.5 -0.125").equals("ok"));
    check(app.command("location").equals("51.500000, -0.125000"));
    Object fix = vm.call(service, "getLastKnownLocation", LAST, "gps");
    check(Double.longBitsToDouble((long) vm.call(fix, "getLatitude", "()D")) == 51.5);
    check(Double.longBitsToDouble((long) vm.call(fix, "getLongitude", "()D")) == -0.125);
    check(vm.call(fix, "hasAccuracy", "()Z").equals(1));
    check(vm.call(fix, "hasSpeed", "()Z").equals(0) && vm.call(fix, "hasBearing", "()Z").equals(0));
    check(vm.call(fix, "getProvider", "()Ljava/lang/String;").equals("gps"));
    app.tick();
    check(received.size() == 2 && vm.call(received.get(1), "getProvider", "()Ljava/lang/String;").equals("gps"));
    check(count[0] == 1);
    vm.clockOffset = 86_400_000L;
    long before = vm.currentTimeMillis();
    // A tick between clock reads must not move the first fix along the route.
    app.clock = () -> clock++;
    check(app.command("location bike").equals("ok"));
    app.clock = () -> clock;
    Object bike = vm.call(service, "getLastKnownLocation", LAST, "gps");
    check((long) vm.call(bike, "getTime", "()J") >= before);
    check(vm.call(bike, "hasSpeed", "()Z").equals(1) && vm.call(bike, "hasBearing", "()Z").equals(1));
    check(vm.call(bike, "getSpeed", "()F").equals(Float.floatToIntBits(6)));
    check(vm.call(bike, "getBearing", "()F").equals(Float.floatToIntBits(90)));
    app.tick();
    clock += 1000;
    app.tick();
    check(count[0] == 3);
    Object later = vm.call(service, "getLastKnownLocation", LAST, "gps");
    check(Float.intBitsToFloat((int) vm.call(later, "getBearing", "()F")) > 90f);
    vm.call(service, "removeUpdates", "(" + LISTENER + ")V", listener);
    clock += 1000;
    app.tick();
    check(count[0] == 3);
    // Queue a fix, turn off location and re-enable before the delivery task gets to run.
    vm.call(service, "requestLocationUpdates", "(Ljava/lang/String;JF" + LISTENER + ")V", "gps", 0L, 0, listener);
    // The command dispatcher ticks before every command. Call the source before that tick.
    check(Locations.command(vm, "none").equals("ok"));
    check(vm.call(service, "isLocationEnabled", "()Z").equals(0));
    check(vm.call(service, "hasProvider", "(Ljava/lang/String;)Z", "gps").equals(1));
    check(vm.call(service, "isProviderEnabled", "(Ljava/lang/String;)Z", "gps").equals(0));
    check(Locations.command(vm, "1,2").equals("ok"));
    app.tick();
    check(count[0] == 4);
    check(app.command("location none").equals("ok"));
    clock += 1000;
    app.tick();
    check(vm.call(service, "getLastKnownLocation", LAST, "gps") == null);
    check(count[0] == 4 && received.size() == 2);
    vm.call(service, "removeUpdates", "(" + LISTENER + ")V", listener);
    modernUpdates(vm, service);
    System.out.println("ART location providers, permissions, first fix, timeout, movement, filters, flush and cancellation passed");
  }

  private static void modernUpdates(Vm vm, Object service) {
    Obj listener = new Obj(LISTENER);
    var events = new java.util.ArrayList<Integer>();
    listener.data = new Dynamic.Target() {
      public boolean matches(String method) {
        return method.equals("onLocationChanged(" + Locations.LOCATION + ")V") || method.equals("onFlushComplete(I)V");
      }
      public Object call(Vm guest, String key, Object[] words) {
        if (key.startsWith("onFlushComplete")) events.add((int) words[1]);
        else events.add((int) Double.longBitsToDouble((long) guest.call(words[1], "getLatitude", "()D")));
        return null;
      }
    };
    Obj builder = vm.construct(BUILDER, "(J)V", 2000L);
    vm.call(builder, "setMinUpdateIntervalMillis", "(J)" + BUILDER, 500L);
    vm.call(builder, "setMinUpdateDistanceMeters", "(F)" + BUILDER, Float.floatToIntBits(10));
    vm.call(builder, "setMaxUpdates", "(I)" + BUILDER, 2);
    vm.call(builder, "setDurationMillis", "(J)" + BUILDER, 1000L);
    Object request = vm.call(builder, "build", "()" + REQUEST);
    vm.call(service, "requestLocationUpdates", UPDATES, "gps", request, null, listener);
    Locations.command(vm, "1 2");
    vm.call(service, "requestFlush", FLUSH, "gps", listener, 17);
    vm.framework.tick();
    check(events.equals(List.of(1, 17)));
    clock += 499;
    Locations.command(vm, "2 3"); // Too soon.
    clock++;
    Locations.command(vm, "1 2.00001"); // Too close.
    Locations.command(vm, "3 4");
    vm.framework.tick();
    check(events.equals(List.of(1, 17, 3)));
    expectUnregistered(vm, service, listener);
    Locations.command(vm, "none");
    vm.call(service, "requestLocationUpdates", UPDATES, "gps", request, null, listener);
    clock += 1000;
    vm.framework.tick();
    Locations.command(vm, "4 5");
    vm.framework.tick();
    check(events.equals(List.of(1, 17, 3)));
    expectUnregistered(vm, service, listener);
    vm.call(service, "requestLocationUpdates", UPDATES, "gps", request, null, listener);
    vm.call(service, "requestFlush", FLUSH, "gps", listener, 18);
    vm.call(service, "removeUpdates", "(" + LISTENER + ")V", listener);
    vm.framework.tick();
    check(events.equals(List.of(1, 17, 3)));
  }

  private static void expectUnregistered(Vm vm, Object service, Obj listener) {
    try {
      vm.call(service, "requestFlush", FLUSH, "gps", listener, 42);
      throw new AssertionError("flush after request ended");
    } catch (Vm.Thrown e) {
      if (!(e.value instanceof IllegalArgumentException)) throw e;
    }
  }
}
