package dev.apksim;

import android.Manifest;
import android.app.Application;
import android.content.ComponentName;
import android.content.IntentFilter;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.pm.ServiceInfo;
import android.content.pm.Signature;
import android.location.Location;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import android.os.RemoteException;
import android.os.SystemClock;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Opt-in GMS Fused Location pilot for issue #1011, built into {@code work/experimental/gms-location.jar}
 * (outside the default {@code work/apksim.jar}) and loaded only when {@code --experimental-gms-location}
 * is passed.
 *
 * <p>Backed by {@link ExternalBinders} and {@link LocationSim}. Serves unmodified
 * {@code com.google.android.gms:play-services-location} clients for {@code getLastLocation()},
 * {@code getCurrentLocation()} and {@code requestLocationUpdates()} with a listener or a callback,
 * with fine vs. coarse-only permission enforcement matching Android's {@code LocationFudger}
 * (~2 km coarsening when only {@code ACCESS_COARSE_LOCATION} is granted).
 */
public final class FusedLocationPilot {
  private static final String GMS_PACKAGE = "com.google.android.gms";
  private static final String VENDING_PACKAGE = "com.android.vending";
  private static final String ACTION_START =
      "com.google.android.location.internal.GoogleLocationManagerService.START";
  private static final ComponentName COMPONENT = new ComponentName(
      GMS_PACKAGE, "com.google.android.location.internal.GoogleLocationManagerService");

  private static final String GMS_BROKER_DESCRIPTOR =
      "com.google.android.gms.common.internal.IGmsServiceBroker";
  private static final String GMS_CALLBACKS_DESCRIPTOR =
      "com.google.android.gms.common.internal.IGmsCallbacks";
  private static final String LOCATION_SERVICE_DESCRIPTOR =
      "com.google.android.gms.location.internal.IGoogleLocationManagerService";
  private static final String LOCATION_STATUS_CALLBACK_DESCRIPTOR =
      "com.google.android.gms.location.internal.ILocationStatusCallback";

  private static final String LOCATION_CALLBACK_DESCRIPTOR =
      "com.google.android.gms.location.ILocationCallback";
  private static final String LOCATION_LISTENER_DESCRIPTOR =
      "com.google.android.gms.location.ILocationListener";
  private static final String PROVIDER_CALLBACK_DESCRIPTOR =
      "com.google.android.gms.location.internal.IFusedLocationProviderCallback";

  private static final int TX_GMS_GET_SERVICE = 46;
  private static final int TX_UPDATE_LOCATION_REQUEST = 59;
  private static final int TX_GET_LAST_LOCATION_LEGACY = 7;
  private static final int TX_GET_LAST_LOCATION_V2 = 80;
  private static final int TX_GET_LAST_LOCATION_V3 = 82;
  private static final int SAFE_PARCEL_MAGIC = 0x4f45;

  // Android LocationFudger default coarse accuracy / grid step (~2000 m).
  private static final double COARSE_GRID_METERS = 2000.0;
  private static final float COARSE_ACCURACY_METERS = 2000.0f;

  // Valid X.509 certificate for synthetic com.google.android.gms PackageInfo.
  private static final String GMS_CERTIFICATE =
      "MIIEQzCCAyugAwIBAgIJAMLgh0ZkSjCNMA0GCSqGSIb3DQEBBAUAMHQxCzAJBgNVBAYTAlVTMRMwEQYD"
          + "VQQIEwpDYWxpZm9ybmlhMRYwFAYDVQQHEw1Nb3VudGFpbiBWaWV3MRQwEgYDVQQKEwtHb29nbGUgSW5j"
          + "LjEQMA4GA1UECxMHQW5kcm9pZDEQMA4GA1UEAxMHQW5kcm9pZDAeFw0wODA4MjEyMzEzMzRaFw0zNjAx"
          + "MDcyMzEzMzRaMHQxCzAJBgNVBAYTAlVTMRMwEQYDVQQIEwpDYWxpZm9ybmlhMRYwFAYDVQQHEw1Nb3Vu"
          + "dGFpbiBWaWV3MRQwEgYDVQQKEwtHb29nbGUgSW5jLjEQMA4GA1UECxMHQW5kcm9pZDEQMA4GA1UEAxMH"
          + "QW5kcm9pZDCCASAwDQYJKoZIhvcNAQEBBQADggENADCCAQgCggEBAKtWLgDYO6IIrgqWbxJOKdoR8qtW"
          + "0I9Y4sypEwPpt1TTcvZApxsdyxMJZ2JORland2qSGT2y5b+3JKkedxiLDmpHpDsz2WCbdxgxRczfey5Y"
          + "ZnTJ4VZbH0xqWVW/8lGmPav5xVwnIiJS6HXk+BVKZF+JcWjAsb/GEuq/eFdpuzSqeYTcfi6idkyugwfY"
          + "wXFU1+5fZKUaRKYCwkkFQVfcAs1fXA5V+++FGfvjJ/CxURaSxaBvGdGDhfXE28LWuT9ozCl5xw4Yq5OG"
          + "azvV24mZVSoOO0yZ31j7kYvtwYK6NeADwbSxDdJEqO4k//0zOHKrUiGYXtqw/A0LFFtqoZKFjnkCAQOj"
          + "gdkwgdYwHQYDVR0OBBYEFMd9jMIhF1Ylmn/Tgt9r45jk14alMIGmBgNVHSMEgZ4wgZuAFMd9jMIhF1Yl"
          + "mn/Tgt9r45jk14aloXikdjB0MQswCQYDVQQGEwJVUzETMBEGA1UECBMKQ2FsaWZvcm5pYTEWMBQGA1UE"
          + "BxMNTW91bnRhaW4gVmlldzEUMBIGA1UEChMLR29vZ2xlIEluYy4xEDAOBgNVBAsTB0FuZHJvaWQxEDAO"
          + "BgNVBAMTB0FuZHJvaWSCCQDC4IdGZEowjTAMBgNVHRMEBTADAQH/MA0GCSqGSIb3DQEBBAUAA4IBAQBt"
          + "0lLO74UwLDYKqs6Tm8/yzKkEu116FmH4rkaymUIE0P9KaMftGlMexFlaYjzmB2OxZyl6euNXEsQH8gjw"
          + "yxCUKRJNexBiGcCEyj6z+a1fuHHvkiaai+KL8W1EyNmgjmyy8AW7P+LLlkR+ho5zEHatRbM/YAnqGcFh"
          + "5iZBqpknHf1SKMXFh4dd239FJ1jWYfbMDMy3NS5CTMQ2XFI1MvcyUTdZPErjQfTbQe3aDQsQcafEQPD+"
          + "nqActifKZ0Np0IS9L9kR/wbNvyz6ENwPiTrjV2KRkEjH78ZMcUQXg0L3BYHJ3lc69Vs5Ddf9uUGGMYld"
          + "X3WfMBEmh/9iFBDAaTCK";

  private static volatile Location lastLocation;

  /**
   * One request: a LocationCallback's binder or a LocationListener's, how many fixes it still gets, and the
   * {@link SystemClock#elapsedRealtime} its duration ends at.
   */
  private record Watcher(boolean callback, AtomicInteger left, long until) {}

  /** What ends a request by itself: LocationRequest's setMaxUpdates() and setDurationMillis(). */
  private record Limits(int updates, long millis) {
    static final Limits NONE = new Limits(Integer.MAX_VALUE, Long.MAX_VALUE);
  }

  // The listener id, "name@hash", of the request the client's getCurrentLocation() makes when it falls back to updates.
  private static final String CURRENT_LOCATION_ID = "GetCurrentLocation@";
  // ILocationCallback's third method, without arguments: that request ends with null.
  private static final int TX_NO_CURRENT_LOCATION = IBinder.FIRST_CALL_TRANSACTION + 2;

  private static final Map<IBinder, Watcher> WATCHERS = new ConcurrentHashMap<>();

  private FusedLocationPilot() {}

  public static void install(Application app) {
    lastLocation = initialLocationFromProperty();

    Signature gmsSig = new Signature(Base64.getDecoder().decode(GMS_CERTIFICATE));
    PackageInfo gms = new PackageInfo();
    gms.packageName = GMS_PACKAGE;
    gms.versionName = "26.48.32 (260800-1038320082)";
    gms.setLongVersionCode(264_832_038L);
    gms.signatures = new Signature[] {gmsSig};
    ApplicationInfo ai = new ApplicationInfo();
    ai.packageName = GMS_PACKAGE;
    ai.name = GMS_PACKAGE;
    ai.enabled = true;
    ai.flags = ApplicationInfo.FLAG_SYSTEM | ApplicationInfo.FLAG_INSTALLED;
    gms.applicationInfo = ai;

    ResolveInfo ri = new ResolveInfo();
    ServiceInfo si = new ServiceInfo();
    si.packageName = GMS_PACKAGE;
    si.name = COMPONENT.getClassName();
    si.exported = true;
    si.enabled = true;
    ri.serviceInfo = si;
    ri.filter = new IntentFilter(ACTION_START);
    ExternalBinders.registerPackage(app, gms, List.of(), List.of(ri));

    PackageInfo vending = new PackageInfo();
    vending.packageName = VENDING_PACKAGE;
    vending.versionName = "55.0.19-34";
    vending.setLongVersionCode(85_501_940L);
    vending.signatures = new Signature[] {gmsSig};
    ApplicationInfo vai = new ApplicationInfo();
    vai.packageName = VENDING_PACKAGE;
    vai.name = VENDING_PACKAGE;
    vai.enabled = true;
    vai.flags = ApplicationInfo.FLAG_SYSTEM | ApplicationInfo.FLAG_INSTALLED;
    vending.applicationInfo = vai;
    ExternalBinders.registerPackage(app, vending, List.of(), List.of());

    ExternalBinders.registerLasting(
        COMPONENT,
        i -> i != null && (ACTION_START.equals(i.getAction()) || COMPONENT.equals(i.getComponent())),
        i -> new LocationServiceBinder(app));

    LocationSim.setObserver(loc -> {
      if (loc == null) {
        lastLocation = null;
      } else {
        Location copy = new Location(loc);
        copy.setProvider("fused");
        lastLocation = copy;
        WATCHERS.forEach((binder, watcher) -> tell(app, binder, watcher));
      }
    });
  }

  public static void reset() {
    lastLocation = null;
    WATCHERS.clear();
    LocationSim.setObserver(null);
  }

  private static Location initialLocationFromProperty() {
    String prop = System.getProperty("apksim.location");
    if (prop == null || prop.isBlank()) return null;
    String[] parts = prop.trim().split("[,\\s]+");
    if (parts.length < 2) return null;
    try {
      Location l = new Location("fused");
      l.setLatitude(Double.parseDouble(parts[0]));
      l.setLongitude(Double.parseDouble(parts[1]));
      l.setAccuracy(5f);
      l.setTime(System.currentTimeMillis());
      l.setElapsedRealtimeNanos(SystemClock.elapsedRealtimeNanos());
      return l;
    } catch (NumberFormatException ignored) {
      return null;
    }
  }

  private static boolean hasFinePermission(Application app) {
    if (app == null) return false;
    return app.checkPermission(Manifest.permission.ACCESS_FINE_LOCATION, Process.myPid(), Process.myUid())
        == PackageManager.PERMISSION_GRANTED;
  }

  private static boolean hasCoarsePermission(Application app) {
    if (app == null) return false;
    return app.checkPermission(Manifest.permission.ACCESS_COARSE_LOCATION, Process.myPid(), Process.myUid())
        == PackageManager.PERMISSION_GRANTED;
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
  private static Location coarsenLocation(Location fine) {
    Location coarse = new Location(fine);
    double latDeg = COARSE_GRID_METERS / 111_000.0;
    double cosLat = Math.max(0.01, Math.cos(Math.toRadians(fine.getLatitude())));
    double lonDeg = COARSE_GRID_METERS / (111_000.0 * cosLat);
    double cLat = Math.round(fine.getLatitude() / latDeg) * latDeg;
    double cLon = wrapLongitude(Math.round(fine.getLongitude() / lonDeg) * lonDeg);
    // Guarantee the coarsened point never accidentally equals the exact fine coordinates.
    if (Math.abs(cLat - fine.getLatitude()) < 1e-5
        && Math.abs(wrapLongitude(cLon - fine.getLongitude())) < 1e-5) {
      cLat = (cLat + latDeg * 0.5 <= 90.0) ? (cLat + latDeg * 0.5) : (cLat - latDeg * 0.5);
    }
    cLat = Math.max(-90.0, Math.min(90.0, cLat));
    cLon = wrapLongitude(cLon);
    coarse.setLatitude(cLat);
    coarse.setLongitude(cLon);
    coarse.setAccuracy(Math.max(fine.getAccuracy(), COARSE_ACCURACY_METERS));
    coarse.removeAltitude();
    coarse.removeSpeed();
    coarse.removeBearing();
    coarse.removeVerticalAccuracy();
    coarse.removeSpeedAccuracy();
    coarse.removeBearingAccuracy();
    return coarse;
  }

  private static Location locationForCaller(Application app) {
    Location l = lastLocation;
    if (l == null) return null;
    if (hasFinePermission(app)) return new Location(l);
    return coarsenLocation(l);
  }

  /** Gives a watcher the current fix, if there is one and the app may know it. Its last one ends the request. */
  private static void tell(Application app, IBinder binder, Watcher watcher) {
    if (SystemClock.elapsedRealtime() >= watcher.until) {
      WATCHERS.remove(binder, watcher);
      return;
    }
    Location l = hasFinePermission(app) || hasCoarsePermission(app) ? locationForCaller(app) : null;
    if (l == null) return;
    int left = watcher.left.getAndDecrement();
    if (left <= 1) WATCHERS.remove(binder, watcher);
    if (left < 1) return;
    Parcel p = Parcel.obtain();
    try {
      p.writeInterfaceToken(watcher.callback ? LOCATION_CALLBACK_DESCRIPTOR : LOCATION_LISTENER_DESCRIPTOR);
      p.writeInt(1);
      if (watcher.callback) {
        // LocationResult { 1: List<Location> }, each one after its size.
        int result = beginSafeParcel(p);
        int list = beginField(p, 1);
        p.writeInt(1);
        int item = p.dataPosition();
        p.writeInt(0);
        l.writeToParcel(p, 0);
        finishSafeParcel(p, item);
        finishSafeParcel(p, list);
        finishSafeParcel(p, result);
      } else {
        l.writeToParcel(p, 0);
      }
      binder.transact(IBinder.FIRST_CALL_TRANSACTION, p, null, IBinder.FLAG_ONEWAY);
    } catch (RemoteException e) {
      WATCHERS.remove(binder, watcher);
    } finally {
      p.recycle();
    }
  }

  /** getCurrentLocation() without a fix: a device completes it with null. */
  private static void tellNone(IBinder callback) {
    Parcel p = Parcel.obtain();
    try {
      p.writeInterfaceToken(LOCATION_CALLBACK_DESCRIPTOR);
      callback.transact(TX_NO_CURRENT_LOCATION, p, null, IBinder.FLAG_ONEWAY);
    } catch (RemoteException ignored) {
    } finally {
      p.recycle();
    }
  }

  private static final class LocationServiceBinder extends Binder {
    private final Application app;

    LocationServiceBinder(Application app) {
      this.app = app;
      attachInterface(null, LOCATION_SERVICE_DESCRIPTOR);
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(LOCATION_SERVICE_DESCRIPTOR);
        return true;
      }
      if (code == TX_GMS_GET_SERVICE) {
        data.enforceInterface(GMS_BROKER_DESCRIPTOR);
        IBinder cb = data.readStrongBinder();
        if (cb != null) {
          Parcel p = Parcel.obtain();
          Parcel r = Parcel.obtain();
          try {
            p.writeInterfaceToken(GMS_CALLBACKS_DESCRIPTOR);
            p.writeInt(0); // ConnectionResult.SUCCESS
            p.writeStrongBinder(this);
            p.writeInt(1);
            new Bundle().writeToParcel(p, 0);
            cb.transact(FIRST_CALL_TRANSACTION, p, r, 0);
          } finally {
            p.recycle();
            r.recycle();
          }
        }
        reply.writeNoException();
        return true;
      }
      data.enforceInterface(LOCATION_SERVICE_DESCRIPTOR);
      switch (code) {
        case TX_GET_LAST_LOCATION_LEGACY, TX_GET_LAST_LOCATION_V2 -> {
          boolean permitted = hasFinePermission(app) || hasCoarsePermission(app);
          if (!permitted) {
            throw new SecurityException("Client must have ACCESS_COARSE_LOCATION or ACCESS_FINE_LOCATION permission");
          }
          reply.writeNoException();
          Location l = locationForCaller(app);
          if (l != null) {
            reply.writeInt(1);
            l.writeToParcel(reply, Parcelable.PARCELABLE_WRITE_RETURN_VALUE);
          } else {
            reply.writeInt(0);
          }
          return true;
        }
        case TX_GET_LAST_LOCATION_V3 -> {
          // getLastLocationWithRequest(LastLocationRequest, ILocationStatusCallback)
          if (data.readInt() != 0) skipSafeParcel(data);
          IBinder statusCb = data.readStrongBinder();
          boolean permitted = hasFinePermission(app) || hasCoarsePermission(app);
          if (statusCb != null) {
            sendLocationStatusCallback(statusCb, permitted);
          }
          reply.writeNoException();
          return true;
        }
        case TX_UPDATE_LOCATION_REQUEST -> {
          updateLocationRequest(data);
          reply.writeNoException();
          return true;
        }
        default -> {
          System.err.println("[apksim] gms-location pilot: unhandled tx=" + code);
          return super.onTransact(code, data, reply, flags);
        }
      }
    }

    /**
     * LocationRequestUpdateData { 1: 1 to add, 2 to remove; 2: LocationRequestInternal { 1: LocationRequest { 6: most
     * updates; 10: duration in ms } }; 3: listener; 4: PendingIntent; 5: callback; 6: who hears how it went; 8: listener id }.
     * A new watcher gets the fix there is at once, then each one LocationSim sends, whatever interval it asked for.
     * getCurrentLocation()'s is answered once, with the fix or with null, and not kept: its client forgets the listener
     * without saying so.
     */
    private void updateLocationRequest(Parcel data) {
      int operation = 1;
      Limits limits = Limits.NONE;
      String id = null;
      IBinder listener = null, callback = null, result = null;
      boolean pendingIntent = false;
      if (data.readInt() != 0) {
        int end = enterSafeParcel(data);
        while (data.dataPosition() < end) {
          int header = data.readInt(), size = fieldSize(data, header), at = data.dataPosition();
          switch (header & 0xFFFF) {
            case 1 -> operation = data.readInt();
            case 2 -> limits = limits(data);
            case 3 -> listener = data.readStrongBinder();
            case 4 -> pendingIntent = size > 0;
            case 5 -> callback = data.readStrongBinder();
            case 6 -> result = data.readStrongBinder();
            case 8 -> id = data.readString();
            default -> {}
          }
          data.setDataPosition(at + size);
        }
      }
      IBinder watcher = callback != null ? callback : listener;
      if (operation != 1) {
        if (watcher != null) WATCHERS.remove(watcher);
        sendProviderResult(result, null);
        return;
      }
      if (!hasFinePermission(app) && !hasCoarsePermission(app)) {
        throw new SecurityException("Client must have ACCESS_COARSE_LOCATION or ACCESS_FINE_LOCATION permission");
      }
      if (watcher == null) {
        String why = pendingIntent ? "location updates to a PendingIntent are not simulated" : "no listener or callback";
        System.err.println("[apksim] gms-location pilot: " + why);
        sendProviderResult(result, why);
        return;
      }
      boolean current = callback != null && id != null && id.startsWith(CURRENT_LOCATION_ID);
      long now = SystemClock.elapsedRealtime();
      long until = limits.millis() < Long.MAX_VALUE - now ? now + limits.millis() : Long.MAX_VALUE;
      Watcher w = new Watcher(callback != null, new AtomicInteger(current ? 1 : limits.updates()), until);
      WATCHERS.put(watcher, w);
      sendProviderResult(result, null);
      tell(app, watcher, w);
      // Still there: there was no fix to give it.
      if (current && WATCHERS.remove(watcher, w)) tellNone(watcher);
    }

    /** LocationRequest's fields 6 and 10, inside a LocationRequestInternal's field 1. */
    private static Limits limits(Parcel data) {
      int updates = Limits.NONE.updates();
      long millis = Limits.NONE.millis();
      int end = enterSafeParcel(data);
      while (data.dataPosition() < end) {
        int header = data.readInt(), size = fieldSize(data, header), at = data.dataPosition();
        if ((header & 0xFFFF) == 1) {
          int request = enterSafeParcel(data);
          while (data.dataPosition() < request) {
            int inner = data.readInt(), length = fieldSize(data, inner), from = data.dataPosition();
            if ((inner & 0xFFFF) == 6) updates = data.readInt();
            if ((inner & 0xFFFF) == 10) millis = data.readLong();
            data.setDataPosition(from + length);
          }
        }
        data.setDataPosition(at + size);
      }
      return new Limits(updates, millis);
    }

    /** FusedLocationProviderResult { 1: Status }: success, or {@code error}. */
    private void sendProviderResult(IBinder cb, String error) {
      if (cb == null) return;
      Parcel p = Parcel.obtain();
      try {
        p.writeInterfaceToken(PROVIDER_CALLBACK_DESCRIPTOR);
        p.writeInt(1);
        int result = beginSafeParcel(p);
        int field = beginField(p, 1);
        int status = beginSafeParcel(p);
        writeIntField(p, 1, error == null ? 0 : 10);
        writeStringField(p, 2, error);
        writeIntField(p, 1000, 1);
        finishSafeParcel(p, status);
        finishSafeParcel(p, field);
        finishSafeParcel(p, result);
        cb.transact(FIRST_CALL_TRANSACTION, p, null, FLAG_ONEWAY);
      } catch (RemoteException ignored) {
      } finally {
        p.recycle();
      }
    }

    private void sendLocationStatusCallback(IBinder cb, boolean permitted) {
      Parcel p = Parcel.obtain();
      try {
        p.writeInterfaceToken(LOCATION_STATUS_CALLBACK_DESCRIPTOR);
        // Arg 1: Status SafeParcelable (0 = SUCCESS, 10 = DEVELOPER_ERROR / security denied)
        p.writeInt(1);
        int sh = beginSafeParcel(p);
        writeIntField(p, 1, permitted ? 0 : 10);
        if (!permitted) {
          writeStringField(p, 2, "Client must have ACCESS_COARSE_LOCATION or ACCESS_FINE_LOCATION permission");
        }
        writeIntField(p, 1000, 1);
        finishSafeParcel(p, sh);

        // Arg 2: Location (nullable; coarsened when only ACCESS_COARSE_LOCATION is held)
        Location l = permitted ? locationForCaller(app) : null;
        if (l != null) {
          p.writeInt(1);
          l.writeToParcel(p, 0);
        } else {
          p.writeInt(0);
        }
        cb.transact(FIRST_CALL_TRANSACTION, p, null, FLAG_ONEWAY);
      } catch (RemoteException ignored) {
      } finally {
        p.recycle();
      }
    }
  }

  private static void skipSafeParcel(Parcel data) {
    int hdr = data.readInt();
    if ((hdr & 0xFFFF) != SAFE_PARCEL_MAGIC) return;
    int sz = (hdr >>> 16) == 0xFFFF ? data.readInt() : (hdr >>> 16);
    data.setDataPosition(data.dataPosition() + sz);
  }

  /** Reads a safe parcel's header: where its fields end. */
  private static int enterSafeParcel(Parcel data) {
    int header = data.readInt();
    int size = fieldSize(data, header);
    return (header & 0xFFFF) == SAFE_PARCEL_MAGIC ? data.dataPosition() + size : data.dataPosition();
  }

  private static int fieldSize(Parcel data, int header) {
    return (header >>> 16) == 0xFFFF ? data.readInt() : (header >>> 16);
  }

  /** A field of a size known only at the end: {@link #finishSafeParcel} writes it. */
  private static int beginField(Parcel p, int fieldId) {
    p.writeInt(0xFFFF0000 | (fieldId & 0xFFFF));
    int pos = p.dataPosition();
    p.writeInt(0);
    return pos;
  }

  private static int beginSafeParcel(Parcel p) {
    p.writeInt(0xFFFF0000 | SAFE_PARCEL_MAGIC);
    int pos = p.dataPosition();
    p.writeInt(0);
    return pos;
  }

  private static void finishSafeParcel(Parcel p, int pos) {
    int end = p.dataPosition();
    p.setDataPosition(pos);
    p.writeInt(end - pos - 4);
    p.setDataPosition(end);
  }

  private static void writeIntField(Parcel p, int fieldId, int val) {
    p.writeInt((4 << 16) | (fieldId & 0xFFFF));
    p.writeInt(val);
  }

  private static void writeStringField(Parcel p, int fieldId, String val) {
    if (val == null) return;
    p.writeInt(0xFFFF0000 | (fieldId & 0xFFFF));
    int pos = p.dataPosition();
    p.writeInt(0);
    p.writeString(val);
    int end = p.dataPosition();
    p.setDataPosition(pos);
    p.writeInt(end - pos - 4);
    p.setDataPosition(end);
  }
}
