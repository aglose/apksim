package dev.apksim;

import android.Manifest;
import android.app.Application;
import android.content.ComponentName;
import android.content.Intent;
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
import java.util.Base64;
import java.util.List;

/**
 * Opt-in Fused Location pilot for issue #1011 ({@code --experimental-gms-location}).
 *
 * <p>Loaded strictly on demand when {@code -Dapksim.experimental.gmsLocation=true} is set (never
 * loaded on ordinary launches or standby JVMs). Uses {@link ExternalBinders} to register synthetic
 * {@code com.google.android.gms} visibility and {@code GoogleLocationManagerService.START}, and
 * consumes simulated fixes from {@link LocationSim} to serve unmodified
 * {@code FusedLocationProviderClient.getLastLocation()} calls.
 */
final class FusedLocationPilot {
  private static final String GMS_PACKAGE = "com.google.android.gms";
  private static final String VENDING_PACKAGE = "com.android.vending";
  private static final String ACTION_START =
      "com.google.android.location.internal.GoogleLocationManagerService.START";
  private static final ComponentName COMPONENT =
      new ComponentName(GMS_PACKAGE, "com.google.android.location.internal.GoogleLocationManagerService");

  private static final String GMS_BROKER_DESCRIPTOR =
      "com.google.android.gms.common.internal.IGmsServiceBroker";
  private static final String GMS_CALLBACKS_DESCRIPTOR =
      "com.google.android.gms.common.internal.IGmsCallbacks";
  private static final String LOCATION_SERVICE_DESCRIPTOR =
      "com.google.android.gms.location.internal.IGoogleLocationManagerService";
  private static final String LOCATION_STATUS_CALLBACK_DESCRIPTOR =
      "com.google.android.gms.location.internal.ILocationStatusCallback";

  private static final int TX_GMS_GET_SERVICE = 46;
  // IGoogleLocationManagerService getLastLocation variants across play-services-location 18..21.3.0
  private static final int TX_GET_LAST_LOCATION_LEGACY = 7;
  private static final int TX_GET_LAST_LOCATION_V2 = 80;
  private static final int TX_GET_LAST_LOCATION_V3 = 82; // getLastLocationWithRequest(LastLocationRequest, ILocationStatusCallback)

  private static final int SAFE_PARCEL_MAGIC = 0x4f45;

  // Standard Google Play Services public X.509 signing certificate (needed by GooglePlayServicesUtil).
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
  private static volatile Application installedApp;

  private FusedLocationPilot() {}

  static void install(Application app) {
    installedApp = app;
    lastLocation = null;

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

    ExternalBinders.register(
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
      }
    });
  }

  static void reset() {
    lastLocation = null;
  }

  private static boolean hasLocationPermission(Application app) {
    if (app == null) return false;
    int pid = Process.myPid();
    int uid = Process.myUid();
    return app.checkPermission(Manifest.permission.ACCESS_FINE_LOCATION, pid, uid) == PackageManager.PERMISSION_GRANTED
        || app.checkPermission(Manifest.permission.ACCESS_COARSE_LOCATION, pid, uid) == PackageManager.PERMISSION_GRANTED;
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
          if (!hasLocationPermission(app)) {
            throw new SecurityException("Client must have ACCESS_COARSE_LOCATION or ACCESS_FINE_LOCATION permission");
          }
          reply.writeNoException();
          Location l = lastLocation;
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
          boolean permitted = hasLocationPermission(app);
          if (statusCb != null) {
            sendLocationStatusCallback(statusCb, permitted);
          }
          reply.writeNoException();
          return true;
        }
        default -> {
          System.err.println("[apksim] gms-location pilot: unhandled tx=" + code);
          return super.onTransact(code, data, reply, flags);
        }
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

        // Arg 2: Location (nullable)
        Location l = permitted ? lastLocation : null;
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
