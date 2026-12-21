package dev.apksim.wear.health;

import android.content.ComponentName;
import android.content.Intent;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import dev.apksim.ExternalBinders;
import dev.apksim.Sensors;
import dev.apksim.SimClock;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * Wear Health Services (WHS) raw {@link Binder#onTransact} / {@link Parcel} emulation for
 * {@code com.google.android.wearable.healthservices} with zero compile-time dependency on
 * {@code androidx.health.services.*}.
 *
 * <p>Covers {@code VersionApiService}, {@code ExerciseClient}, {@code MeasureClient},
 * {@code PassiveMonitoringClient}, and {@code HealthServicesClient}, registered lazily via
 * {@link ExternalBinders} and controlled deterministically via {@code whs ...} commands.
 */
public final class WhsService {
  public static final String PACKAGE = "com.google.android.wearable.healthservices";
  public static final String ACTION_BIND = "com.google.android.wearable.healthservices.BIND";
  public static final String ACTION_EXERCISE = "hs.exerciseclient.BIND";
  public static final String ACTION_MEASURE = "hs.measureclient.BIND";
  public static final String ACTION_PASSIVE = "hs.passiveclient.BIND";
  public static final String ACTION_HEALTH_SERVICES = "hs.healthservicesclient.BIND";
  public static final String ACTION_VERSION = "hs.versionclient.BIND";
  public static final ComponentName COMPONENT = new ComponentName(PACKAGE, PACKAGE + ".HealthServicesService");

  public static final int API_VERSION = 3;

  // Transaction codes matching androidx.health.services.client.impl.I*ApiService
  public static final int TX_GET_API_VERSION = IBinder.FIRST_CALL_TRANSACTION; // 1
  public static final int TX_START_EXERCISE = IBinder.FIRST_CALL_TRANSACTION + 1; // 2
  public static final int TX_PAUSE_EXERCISE = IBinder.FIRST_CALL_TRANSACTION + 2; // 3
  public static final int TX_RESUME_EXERCISE = IBinder.FIRST_CALL_TRANSACTION + 3; // 4
  public static final int TX_END_EXERCISE = IBinder.FIRST_CALL_TRANSACTION + 4; // 5
  public static final int TX_GET_EXERCISE_STATE = IBinder.FIRST_CALL_TRANSACTION + 6; // 7
  public static final int TX_GET_CAPABILITIES = IBinder.FIRST_CALL_TRANSACTION + 11; // 12
  public static final int TX_REGISTER_MEASURE = IBinder.FIRST_CALL_TRANSACTION + 7;
  public static final int TX_UNREGISTER_MEASURE = IBinder.FIRST_CALL_TRANSACTION + 8;
  public static final int TX_SET_PASSIVE_LISTENER = IBinder.FIRST_CALL_TRANSACTION + 9;
  public static final int TX_CLEAR_PASSIVE_LISTENER = IBinder.FIRST_CALL_TRANSACTION + 10;

  private static volatile String exerciseState = "ENDED"; // PREPARED, ACTIVE, PAUSED, ENDED
  private static volatile String exerciseType = "RUNNING";
  private static volatile long exerciseStartMs;
  private static volatile double heartRateBpm = 72.0;
  private static volatile long steps;
  private static volatile double calories;
  private static volatile double distanceMeters;
  private static final List<IBinder> MEASURE_CALLBACKS = new CopyOnWriteArrayList<>();
  private static final List<IBinder> PASSIVE_CALLBACKS = new CopyOnWriteArrayList<>();
  private static final Map<String, Double> PASSIVE_GOALS = Collections.synchronizedMap(new LinkedHashMap<>());

  private static volatile IBinder binderInstance;

  private WhsService() {}

  public static void register() {
    ExternalBinders.register(
        COMPONENT,
        WhsService::matches,
        intent -> binder(),
        false);
  }

  private static boolean matches(Intent intent) {
    if (intent == null) return false;
    String action = intent.getAction();
    if (action != null && (action.startsWith(PACKAGE) || action.startsWith("hs."))) return true;
    if (PACKAGE.equals(intent.getPackage())) return true;
    ComponentName cn = intent.getComponent();
    return cn != null && PACKAGE.equals(cn.getPackageName());
  }

  public static IBinder binder() {
    if (binderInstance == null) {
      binderInstance = new WhsBinder();
    }
    return binderInstance;
  }

  public static void reset() {
    exerciseState = "ENDED";
    exerciseType = "RUNNING";
    exerciseStartMs = 0L;
    heartRateBpm = 72.0;
    steps = 0L;
    calories = 0.0;
    distanceMeters = 0.0;
    MEASURE_CALLBACKS.clear();
    PASSIVE_CALLBACKS.clear();
    PASSIVE_GOALS.clear();
  }

  /** Control command: {@code whs status|hr BPM|steps N|calories KCAL|distance M|exercise start|pause|resume|end [TYPE]|passive goal TYPE VAL}. */
  public static String command(String[] a) {
    if (a.length < 2 || "status".equals(a[1])) {
      return status();
    }
    switch (a[1]) {
      case "hr" -> {
        if (a.length < 3) return "error: usage: whs hr BPM";
        heartRateBpm = Double.parseDouble(a[2]);
        try {
          Sensors.command(new String[] {"sensor", "heart-rate", a[2]});
        } catch (RuntimeException ignored) {
        }
        notifyMeasure("HEART_RATE_BPM", heartRateBpm);
        return status();
      }
      case "steps" -> {
        if (a.length < 3) return "error: usage: whs steps N";
        steps = Long.parseLong(a[2]);
        try {
          Sensors.command(new String[] {"sensor", "steps", a[2]});
        } catch (RuntimeException ignored) {
        }
        notifyMeasure("STEPS", steps);
        return status();
      }
      case "calories" -> {
        if (a.length < 3) return "error: usage: whs calories KCAL";
        calories = Double.parseDouble(a[2]);
        notifyMeasure("CALORIES", calories);
        return status();
      }
      case "distance" -> {
        if (a.length < 3) return "error: usage: whs distance METERS";
        distanceMeters = Double.parseDouble(a[2]);
        notifyMeasure("DISTANCE", distanceMeters);
        return status();
      }
      case "exercise" -> {
        if (a.length < 3) return "error: usage: whs exercise prepare|start|pause|resume|end [TYPE]";
        switch (a[2]) {
          case "prepare" -> {
            if (a.length > 3) exerciseType = a[3].toUpperCase(Locale.ROOT);
            exerciseState = "PREPARED";
          }
          case "start" -> {
            if (a.length > 3) exerciseType = a[3].toUpperCase(Locale.ROOT);
            exerciseState = "ACTIVE";
            exerciseStartMs = SimClock.currentTimeMillis();
          }
          case "pause" -> exerciseState = "PAUSED";
          case "resume" -> exerciseState = "ACTIVE";
          case "end" -> exerciseState = "ENDED";
          default -> {
            return "error: unknown exercise action: " + a[2];
          }
        }
        return status();
      }
      case "passive" -> {
        if (a.length >= 5 && "goal".equals(a[2])) {
          String type = a[3].toUpperCase(Locale.ROOT);
          double val = Double.parseDouble(a[4]);
          PASSIVE_GOALS.put(type, val);
          notifyPassiveGoal(type, val);
          return "ok passive goal " + type + "=" + val;
        }
        return "error: usage: whs passive goal TYPE VALUE";
      }
      default -> {
        return "error: usage: whs status|hr BPM|steps N|calories KCAL|distance M|exercise start|pause|resume|end [TYPE]|passive goal TYPE VALUE";
      }
    }
  }

  public static String status() {
    return String.format(
        Locale.ROOT,
        "whs state=%s type=%s hr=%.1f steps=%d calories=%.1f distance=%.1fm measureListeners=%d passiveListeners=%d",
        exerciseState, exerciseType, heartRateBpm, steps, calories, distanceMeters,
        MEASURE_CALLBACKS.size(), PASSIVE_CALLBACKS.size());
  }

  private static void notifyMeasure(String dataType, double value) {
    if (MEASURE_CALLBACKS.isEmpty()) return;
    for (IBinder cb : new ArrayList<>(MEASURE_CALLBACKS)) {
      Parcel data = Parcel.obtain();
      try {
        data.writeInterfaceToken(PACKAGE + ".IMeasureCallback");
        data.writeString(dataType);
        data.writeDouble(value);
        data.writeLong(SimClock.currentTimeMillis());
        cb.transact(IBinder.FIRST_CALL_TRANSACTION, data, null, IBinder.FLAG_ONEWAY);
      } catch (RemoteException e) {
        MEASURE_CALLBACKS.remove(cb);
      } finally {
        data.recycle();
      }
    }
  }

  private static void notifyPassiveGoal(String dataType, double value) {
    if (PASSIVE_CALLBACKS.isEmpty()) return;
    for (IBinder cb : new ArrayList<>(PASSIVE_CALLBACKS)) {
      Parcel data = Parcel.obtain();
      try {
        data.writeInterfaceToken(PACKAGE + ".IPassiveListenerCallback");
        data.writeString(dataType);
        data.writeDouble(value);
        data.writeLong(SimClock.currentTimeMillis());
        cb.transact(IBinder.FIRST_CALL_TRANSACTION, data, null, IBinder.FLAG_ONEWAY);
      } catch (RemoteException e) {
        PASSIVE_CALLBACKS.remove(cb);
      } finally {
        data.recycle();
      }
    }
  }

  private static final class WhsBinder extends Binder {
    WhsBinder() {
      attachInterface(null, PACKAGE + ".IHealthServicesService");
    }

    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(PACKAGE + ".IHealthServicesService");
        return true;
      }
      // Accept any WHS AIDL descriptor (VersionApiService, ExerciseApiService, MeasureApiService, PassiveMonitoringApiService)
      switch (code) {
        case TX_GET_API_VERSION -> {
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(API_VERSION);
          }
          return true;
        }
        case TX_GET_CAPABILITIES -> {
          Bundle caps = new Bundle();
          caps.putStringArray("exercise_types", new String[] {"RUNNING", "WALKING", "BIKING", "SWIMMING", "WORKOUT"});
          caps.putStringArray("data_types", new String[] {"HEART_RATE_BPM", "STEPS", "CALORIES", "DISTANCE", "SPEED"});
          caps.putInt("api_version", API_VERSION);
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(1);
            caps.writeToParcel(reply, 0);
          }
          return true;
        }
        case TX_START_EXERCISE -> {
          String type = data.dataAvail() > 0 ? readOptionalString(data) : null;
          if (type != null && !type.isEmpty()) exerciseType = type;
          exerciseState = "ACTIVE";
          exerciseStartMs = SimClock.currentTimeMillis();
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(1);
          }
          return true;
        }
        case TX_PAUSE_EXERCISE -> {
          exerciseState = "PAUSED";
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(1);
          }
          return true;
        }
        case TX_RESUME_EXERCISE -> {
          exerciseState = "ACTIVE";
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(1);
          }
          return true;
        }
        case TX_END_EXERCISE -> {
          exerciseState = "ENDED";
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(1);
          }
          return true;
        }
        case TX_GET_EXERCISE_STATE -> {
          Bundle st = new Bundle();
          st.putString("state", exerciseState);
          st.putString("type", exerciseType);
          st.putLong("start_ms", exerciseStartMs);
          st.putDouble("heart_rate_bpm", heartRateBpm);
          st.putLong("steps", steps);
          st.putDouble("calories", calories);
          st.putDouble("distance_m", distanceMeters);
          if (reply != null) {
            reply.writeNoException();
            reply.writeInt(1);
            st.writeToParcel(reply, 0);
          }
          return true;
        }
        case TX_REGISTER_MEASURE -> {
          IBinder cb = readOptionalBinder(data);
          if (cb != null && !MEASURE_CALLBACKS.contains(cb)) MEASURE_CALLBACKS.add(cb);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_UNREGISTER_MEASURE -> {
          IBinder cb = readOptionalBinder(data);
          if (cb != null) MEASURE_CALLBACKS.remove(cb);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_SET_PASSIVE_LISTENER -> {
          IBinder cb = readOptionalBinder(data);
          if (cb != null && !PASSIVE_CALLBACKS.contains(cb)) PASSIVE_CALLBACKS.add(cb);
          if (reply != null) reply.writeNoException();
          return true;
        }
        case TX_CLEAR_PASSIVE_LISTENER -> {
          PASSIVE_CALLBACKS.clear();
          if (reply != null) reply.writeNoException();
          return true;
        }
        default -> {
          return super.onTransact(code, data, reply, flags);
        }
      }
    }

    private static String readOptionalString(Parcel data) {
      int pos = data.dataPosition();
      try {
        String s = data.readString();
        if (s != null && s.startsWith(PACKAGE + ".")) {
          return data.dataAvail() > 0 ? data.readString() : null;
        }
        return s;
      } catch (RuntimeException e) {
        data.setDataPosition(pos);
        return null;
      }
    }

    private static IBinder readOptionalBinder(Parcel data) {
      int pos = data.dataPosition();
      try {
        // Skip interface token if present
        String first = data.readString();
        if (first != null && first.startsWith(PACKAGE + ".")) {
          return data.dataAvail() > 0 ? data.readStrongBinder() : null;
        }
      } catch (RuntimeException ignored) {
      }
      data.setDataPosition(pos);
      try {
        return data.dataAvail() > 0 ? data.readStrongBinder() : null;
      } catch (RuntimeException e) {
        return null;
      }
    }
  }
}
