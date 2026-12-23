package dev.apksim.wear;

import android.content.ComponentName;
import android.content.Intent;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.ExternalBinders;
import dev.apksim.Sensors;
import java.util.ArrayDeque;
import java.util.function.Supplier;

/**
 * Health Services on a watch: the com.google.android.wearable.healthservices app that androidx.health.services.client
 * binds. Without it the client's futures never complete, so an app waits on its first capability check for ever.
 *
 * <p>Each client class binds a service of its own, by action, with an AIDL interface of its own: requests, replies and
 * events are protobuf messages, each a byte array in the Parcel. The transaction codes and message fields here are
 * those of health-services-client 1.0.0 and 1.1.0, which are the same.
 *
 * <p>Registered for a watch only ({@link ExternalBinders}); each Binder is made at the first bind, and no other device
 * loads this class. Values are the device's ({@link Sensors}): `sensor heart-rate 72` reaches a sensor listener and
 * Health Services alike.
 */
public final class HealthServices {
  static final String PACKAGE = "com.google.android.wearable.healthservices";
  static final String AIDL = "androidx.health.services.client.impl.";

  private static boolean registered;
  private static volatile boolean present;
  private static MeasureService measure;

  private HealthServices() {}

  /** The device is a watch, or (the `device` command) no longer one. */
  public static synchronized void install(boolean watch) {
    present = watch;
    if (!watch || registered) return;
    registered = true;
    register("hs.measureclient.BIND", "MeasureService", HealthServices::measure);
    Sensors.onHeartRate(HealthServices::heartRateChanged);
  }

  private static void register(String action, String service, Supplier<IBinder> binder) {
    ExternalBinders.registerLasting(new ComponentName(PACKAGE, PACKAGE + "." + service),
        i -> present && action.equals(i.getAction()) && forPackage(i), i -> binder.get());
  }

  private static boolean forPackage(Intent i) {
    return i.getPackage() == null || PACKAGE.equals(i.getPackage());
  }

  private static synchronized IBinder measure() {
    if (measure == null) measure = new MeasureService();
    return measure;
  }

  private static void heartRateChanged() {
    MeasureService m;
    synchronized (HealthServices.class) {
      m = present ? measure : null;
    }
    if (m != null) m.heartRateChanged();
  }

  /**
   * Between tests, with ExternalBinders.clear(): the next test's setup registers again. The services stay, emptied: the
   * client is a static of the app's, which the next test shares, and goes on with the Binder it has.
   */
  public static synchronized void reset() {
    registered = false;  // `present` stays, for a bind made before the next setup: ExternalBinders keeps it until then
    if (measure != null) measure.close();
    Sensors.onHeartRate(null);
  }

  /** What Health Services' interfaces have in common. */
  abstract static class Service extends Binder {
    private final String descriptor;

    Service(String name) {
      descriptor = AIDL + name;
    }

    @Override
    protected final boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(descriptor);
        return true;
      }
      if (code < FIRST_CALL_TRANSACTION || code > LAST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
      data.enforceInterface(descriptor);
      if (call(code, data, reply)) return true;
      System.err.println("[apksim] health services: " + descriptor + " call " + code + " is not supported");
      return super.onTransact(code, data, reply, flags);
    }

    /** Answers one call, or returns false for a call it does not know. */
    abstract boolean call(int code, Parcel data, Parcel reply) throws RemoteException;

    /** A nullable message parameter. */
    static byte[] message(Parcel data) {
      return data.readInt() == 0 ? null : data.createByteArray();
    }

    static void answer(Parcel reply, byte[] message) {
      reply.writeNoException();
      reply.writeInt(1);
      reply.writeByteArray(message);
    }

    /** Completes a call's IStatusCallback: with success, or failure when there is an error. */
    static void status(IBinder callback, String error) {
      if (callback == null) return;
      Parcel p = Parcel.obtain();
      try {
        p.writeInterfaceToken(AIDL + "internal.IStatusCallback");
        if (error != null) p.writeString(error);
        send(callback, error == null ? 1 : 2, p);
      } finally {
        p.recycle();
      }
    }

    /**
     * What clients are told, in the order it was added whichever threads add it: add with the service's lock held, and call
     * {@link #send} without it, since a client's executor may run the app's code, which may wait for a call to the service.
     */
    static final class Outbox {
      private final ArrayDeque<Runnable> events = new ArrayDeque<>();
      private boolean sending;

      synchronized void add(Runnable event) {
        events.add(event);
      }

      /** Whether an event is on its way: one more added now waits for the app's code that hears it. */
      synchronized boolean sending() {
        return sending;
      }

      /** Returns with everything sent, or left to the thread that is sending. */
      void send() {
        while (true) {
          Runnable event;
          synchronized (this) {
            if (sending || events.isEmpty()) return;
            sending = true;
            event = events.poll();
          }
          try {
            event.run();
          } finally {
            synchronized (this) {
              sending = false;
            }
          }
        }
      }
    }

    /** Sends an event message to one of the client's callback interfaces. */
    static void event(IBinder callback, String name, int code, byte[] message) {
      Parcel p = Parcel.obtain();
      try {
        p.writeInterfaceToken(AIDL + name);
        p.writeInt(1);
        p.writeByteArray(message);
        send(callback, code, p);
      } finally {
        p.recycle();
      }
    }

    /**
     * One-way, as the client declares them. The client hands the event to the app's executor; what an executor that
     * runs it at once lets the app throw is logged and dropped, as on a device's binder thread.
     */
    private static void send(IBinder callback, int code, Parcel p) {
      try {
        callback.transact(code, p, null, FLAG_ONEWAY);
      } catch (RemoteException | RuntimeException e) {
        System.err.println("[apksim] health services: a callback threw");
        e.printStackTrace();
      }
    }
  }

  /**
   * The client's failure for a permission the app lacks: it makes a SecurityException of a message that starts with
   * "Missing permissions", and a HealthServicesException of any other.
   */
  static String missing(String permission) {
    return "Missing permissions: " + permission;
  }
}
