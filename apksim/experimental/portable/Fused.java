package pilot;

import java.io.IOException;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/** FusedLocationProviderClient, backed only by simulated fixes. */
public final class Fused extends PlayServices {
  private static final String SERVICE = GMS + ".location.internal.IGoogleLocationManagerService";
  private static final String CALLBACK = GMS + ".location.ILocationCallback";
  private static final String DENIED = "Client must have ACCESS_COARSE_LOCATION or ACCESS_FINE_LOCATION permission";
  private static final double COARSE_GRID_METERS = 2000.0;
  private volatile LocationFix last;
  private record Watch(boolean callback, AtomicInteger remaining, long until) {}
  private final Map<RemoteBinder, Watch> watches = new ConcurrentHashMap<>();

  @Override public void install(Registry registry) {
    String name = "com.google.android.location.internal.GoogleLocationManagerService";
    register(registry, name + ".START", name, broker(new Service(), null));
    last = host.currentLocation();
    host.observeLocation(fix -> {
      last = fix;
      if (fix != null) watches.forEach(this::tell);
    });
  }

  @Override public void close() {
    watches.clear();
    last = null;
  }

  private static double wrapLongitude(double lon) {
    if (!Double.isFinite(lon)) return 0.0;
    double wrapped = Math.IEEEremainder(lon, 360.0);
    return wrapped == -0.0 ? 0.0 : wrapped;
  }

  /**
   * Returns a coarsened copy of {@code fine}, matching Android's {@code LocationFudger} behavior
   * when the caller holds only {@code ACCESS_COARSE_LOCATION} (never returns precise coordinates,
   * accuracy &gt;= 2000 m, fine-only fields stripped, latitude in [-90, 90], longitude wrapped to
   * [-180, 180]).
   */
  private static LocationFix coarsenLocation(LocationFix fine) {
    double latDeg = COARSE_GRID_METERS / 111_000.0;
    double cosLat = Math.max(0.01, Math.cos(Math.toRadians(fine.latitude())));
    double lonDeg = COARSE_GRID_METERS / (111_000.0 * cosLat);
    double cLat = Math.round(fine.latitude() / latDeg) * latDeg;
    double cLon = wrapLongitude(Math.round(fine.longitude() / lonDeg) * lonDeg);
    // Guarantee the coarsened point never accidentally equals the exact fine coordinates.
    if (Math.abs(cLat - fine.latitude()) < 1e-5
        && Math.abs(wrapLongitude(cLon - fine.longitude())) < 1e-5) {
      cLat = (cLat + latDeg * 0.5 <= 90.0) ? (cLat + latDeg * 0.5) : (cLat - latDeg * 0.5);
    }
    cLat = Math.max(-90.0, Math.min(90.0, cLat));
    cLon = wrapLongitude(cLon);
    return new LocationFix("fused", cLat, cLon, Math.max(2000f, fine.accuracy()), fine.timeMs(), fine.elapsedRealtimeNanos());
  }

  private LocationFix location() {
    LocationFix l = last;
    if (host.checkPermission("android.permission.ACCESS_FINE_LOCATION")) {
      if (l == null) return null;
      return new LocationFix("fused", l.latitude(), l.longitude(), l.accuracy(), l.timeMs(), l.elapsedRealtimeNanos(),
          l.hasAltitude(), l.altitude(), l.hasSpeed(), l.speed(), l.hasBearing(), l.bearing());
    }
    if (!host.checkPermission("android.permission.ACCESS_COARSE_LOCATION")) throw new SecurityException(DENIED);
    return l == null ? null : coarsenLocation(l);
  }

  private static void writeFix(Output out, LocationFix fix) {
    out.writeInt(fix == null ? 0 : 1);
    if (fix != null) out.writeLocation(fix);
  }

  private static void status(Output out, String error) {
    object(out, p -> {
      number(p, 1, error == null ? 0 : 10);
      string(p, 2, error);
      number(p, 1000, 1);
    });
  }

  private static void notify(RemoteBinder cb, String type, java.util.function.Consumer<Output> body) {
    if (cb == null) return;
    try {
      cb.transactOneway(1, p -> {
        p.writeInterfaceToken(GMS + ".location.internal." + type);
        p.writeInt(1);
        body.accept(p);
      });
    } catch (IOException e) { throw new java.io.UncheckedIOException(e); }
  }

  private final class Service implements Endpoint {
    @Override public String interfaceDescriptor() { return SERVICE; }
    @Override public boolean transact(int code, Input in, Output out, int flags) {
      in.enforceInterface(SERVICE);
      switch (code) {
        case 7, 80 -> {
          LocationFix fix = location();
          out.writeNoException();
          writeFix(out, fix);
          return true;
        }
        case 82 -> {
          if (in.readInt() != 0) fields(in, (tag, next) -> {});
          RemoteBinder cb = in.readStrongBinder();
          try {
            LocationFix fix = location();
            Fused.notify(cb, "ILocationStatusCallback", p -> { status(p, null); writeFix(p, fix); });
          } catch (SecurityException e) {
            Fused.notify(cb, "ILocationStatusCallback", p -> { status(p, DENIED); writeFix(p, null); });
          }
        }
        case 59 -> update(in);
        default -> { return false; }
      }
      if (out != null) out.writeNoException();
      return true;
    }
  }

  private static final class Update {
    int operation = 1, count = Integer.MAX_VALUE;
    long duration = Long.MAX_VALUE;
    RemoteBinder listener, callback, result;
    String id;

    Update(Input in) {
      if (in.readInt() == 0) return;
      fields(in, (tag, end) -> {
        switch (tag) {
          case 1 -> operation = in.readInt();
          case 2 -> fields(in, (inner, limit) -> {
            if (inner == 1) fields(in, (field, next) -> {
              if (field == 6) count = in.readInt();
              if (field == 10) duration = in.readLong();
            });
          });
          case 3 -> listener = in.readStrongBinder();
          case 5 -> callback = in.readStrongBinder();
          case 6 -> result = in.readStrongBinder();
          case 8 -> id = in.readString();
        }
      });
    }
  }

  private void update(Input in) {
    Update u = new Update(in);
    RemoteBinder target = u.callback == null ? u.listener : u.callback;
    boolean once = u.callback != null && u.id != null && u.id.startsWith("GetCurrentLocation@");
    Watch watch = null;
    if (u.operation != 1) {
      if (target != null) watches.remove(target);
    } else if (target != null) {
      location(); // validate permission before accepting an update
      long now = host.elapsedRealtimeMs();
      watch = new Watch(u.callback != null, new AtomicInteger(once ? 1 : u.count),
          u.duration < Long.MAX_VALUE - now ? now + u.duration : Long.MAX_VALUE);
      watches.put(target, watch);
    }
    String error = u.operation == 1 && target == null ? "Location updates require a listener or callback" : null;
    notify(u.result, "IFusedLocationProviderCallback", p -> object(p, q -> field(q, 1, r -> status(r, error))));
    if (watch == null) return;
    tell(target, watch);
    if (once && watches.remove(target, watch)) {
      try { target.transactOneway(3, p -> p.writeInterfaceToken(CALLBACK)); }
      catch (IOException ignored) {}
    }
  }

  private void tell(RemoteBinder target, Watch watch) {
    if (host.elapsedRealtimeMs() >= watch.until()) {
      watches.remove(target, watch);
      return;
    }
    try {
      LocationFix fix = location();
      if (fix == null) return;
      int left = watch.remaining().getAndDecrement();
      if (left <= 1) watches.remove(target, watch);
      if (left <= 0) return;
      target.transactOneway(1, p -> {
        p.writeInterfaceToken(watch.callback() ? CALLBACK : GMS + ".location.ILocationListener");
        p.writeInt(1);
        if (watch.callback()) object(p, q -> field(q, 1, r -> {
          r.writeInt(1);
          sized(r, item -> item.writeLocation(fix));
        }));
        else p.writeLocation(fix);
      });
    } catch (IOException | SecurityException e) { watches.remove(target, watch); }
  }
}
