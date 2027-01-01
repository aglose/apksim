package dev.apksim;

import android.app.Application;
import android.app.PendingIntent;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.function.Consumer;

/**
 * Glasses Core ({@code com.google.android.glasses.core}), the glasses' companion on the phone, as far as Jetpack
 * Projected ({@code androidx.xr.projected}) reaches it: the services behind {@code androidx.xr.projected.ACTION_BIND}
 * ({@code IProjectedService}: battery, device state, the camera button, window flags, permission requests) and {@code
 * ACTION_ENGAGEMENT_BIND} ({@code IEngagementModeService}: visuals and audio on or off).
 *
 * <p>The library finds each among the system's services and binds it, so a stand-in system package has them
 * ({@link ExternalBinders}). The binders speak the library's stable AIDL, version 1, by its transaction numbers: its
 * classes are the app's, and R8 may have renamed them. Not done: the glasses' audio devices (the list is empty).
 */
final class GlassesCore {
  private static final String PACKAGE = "com.google.android.glasses.core";
  private static final String ACTION_BIND = "androidx.xr.projected.ACTION_BIND";
  private static final String ACTION_ENGAGEMENT_BIND = "androidx.xr.projected.ACTION_ENGAGEMENT_BIND";
  private static final ComponentName PROJECTED_SERVICE = new ComponentName(PACKAGE, PACKAGE + ".projected.ProjectedService");
  private static final ComponentName ENGAGEMENT_SERVICE = new ComponentName(PACKAGE, PACKAGE + ".projected.EngagementModeService");
  /** Where a projected permission request sends the glasses while the phone asks. */
  private static final ComponentName PERMISSION_PROMPT = new ComponentName(PACKAGE, PACKAGE + ".projected.PermissionPromptActivity");

  private static final String PLATFORM = "androidx.xr.projected.platform.";
  private static final String SERVICE = PLATFORM + "IProjectedService";
  private static final String ENGAGEMENT = PLATFORM + "IEngagementModeService";
  private static final String BATTERY_LISTENER = PLATFORM + "IBatteryStateListener";
  private static final String STATE_LISTENER = PLATFORM + "IProjectedDeviceStateListener";
  private static final String INPUT_LISTENER = PLATFORM + "IProjectedInputEventListener";
  private static final String PERMISSION_CALLBACK = PLATFORM + "IProjectedPermissionRequestCallback";
  private static final String ENGAGEMENT_CALLBACK = PLATFORM + "IEngagementModeCallback";

  private static final int VERSION = 1;
  private static final int GET_INTERFACE_VERSION = 0xffffff;

  // IProjectedService, in the order it declares them.
  private static final int REGISTER_INPUT_LISTENER = 1;
  private static final int UNREGISTER_INPUT_LISTENER = 2;
  private static final int ADD_WINDOW_FLAGS = 3;
  private static final int CLEAR_WINDOW_FLAGS = 4;
  private static final int IS_DISPLAY_CAPABLE = 5;
  private static final int REGISTER_STATE_LISTENER = 6;
  private static final int UNREGISTER_STATE_LISTENER = 7;
  private static final int GET_AUDIO_DEVICE_IDS = 8;
  private static final int REGISTER_BATTERY_LISTENER = 9;
  private static final int UNREGISTER_BATTERY_LISTENER = 10;
  private static final int LAUNCH_PERMISSION_REQUEST = 11;
  private static final int FINISH_PERMISSION_REQUEST = 12;
  private static final int SET_INPUT_RECEIVER = 13;
  private static final int CLEAR_INPUT_RECEIVER = 14;

  // IEngagementModeService, both oneway.
  private static final int REGISTER_ENGAGEMENT_CALLBACK = 1;
  private static final int UNREGISTER_ENGAGEMENT_CALLBACK = 2;

  /** ProjectedDeviceState. */
  private static final int INACTIVE = 0, ACTIVE = 1, DESTROYED = 2;
  /** ProjectedPermissionRequestState.ALLOWED. */
  private static final int ALLOWED = 0;
  /** ProjectedInputAction.TOGGLE_APP_CAMERA. */
  private static final int TOGGLE_APP_CAMERA = 0;
  private static final int VISUALS_ON = 1, AUDIO_ON = 2;

  private final Application app;
  private final List<IBinder> batteryListeners = new CopyOnWriteArrayList<>();
  private final List<IBinder> stateListeners = new CopyOnWriteArrayList<>();
  private final List<IBinder> inputListeners = new CopyOnWriteArrayList<>();
  private final List<IBinder> engagementCallbacks = new CopyOnWriteArrayList<>();
  private final IBinder projectedService = new ProjectedService();
  private final IBinder engagementService = new EngagementService();

  private volatile int battery = 80;
  private volatile boolean charging;
  private volatile boolean active = true;
  private volatile boolean connected = true;
  private volatile boolean visuals = true;
  private volatile boolean audio = true;
  private volatile int windowFlags;
  private volatile PendingIntent inputReceiver;
  private volatile int permissionRequests;

  /** Declares the two services as a system package's and answers their binds. */
  GlassesCore(Application app) {
    this.app = app;
    ApplicationInfo application = new ApplicationInfo();
    application.packageName = PACKAGE;
    application.flags = ApplicationInfo.FLAG_SYSTEM | ApplicationInfo.FLAG_INSTALLED;
    application.enabled = true;
    PackageInfo info = new PackageInfo();
    info.packageName = PACKAGE;
    info.applicationInfo = application;
    ExternalBinders.registerPackage(app, info, null, null);
    ExternalBinders.register(PROJECTED_SERVICE, i -> meant(i, PROJECTED_SERVICE, ACTION_BIND), i -> projectedService);
    ExternalBinders.register(ENGAGEMENT_SERVICE, i -> meant(i, ENGAGEMENT_SERVICE, ACTION_ENGAGEMENT_BIND), i -> engagementService);
  }

  private static boolean meant(Intent i, ComponentName service, String action) {
    if (i.getComponent() != null) return i.getComponent().equals(service);
    return action.equals(i.getAction()) && (i.getPackage() == null || i.getPackage().equals(PACKAGE));
  }

  void describe(JsonOut o) {
    o.key("active").bool(active).key("battery").num(battery).key("charging").bool(charging).key("visuals").bool(visuals)
        .key("audio").bool(audio).key("windowFlags").num(windowFlags).key("inputReceiver").bool(inputReceiver != null)
        .key("permissionRequests").num(permissionRequests).key("listeners").obj().key("battery").num(batteryListeners.size())
        .key("deviceState").num(stateListeners.size()).key("input").num(inputListeners.size())
        .key("engagement").num(engagementCallbacks.size()).endObj();
  }

  /** "active, battery 80%, visuals on, audio on" */
  String summary() {
    return (active ? "active" : "inactive") + ", battery " + battery + "%" + (charging ? " charging" : "") + ", visuals " + onOff(visuals)
        + ", audio " + onOff(audio);
  }

  static String onOff(boolean on) {
    return on ? "on" : "off";
  }

  void battery(int level, boolean charging) {
    if (level == battery && charging == this.charging) return;
    battery = level;
    this.charging = charging;
    batteryListeners.forEach(this::sendBattery);
  }

  void active(boolean on) {
    if (on == active) return;
    active = on;
    stateListeners.forEach(this::sendDeviceState);
  }

  /** The glasses went or came back: a listener hears DESTROYED, and one registered later the state they are in. */
  void connected(boolean on) {
    connected = on;
    stateListeners.forEach(this::sendDeviceState);
    if (on) return;
    // They were of activities that end now, or were asked for with the device's context.
    for (List<IBinder> l : List.of(stateListeners, inputListeners, batteryListeners, engagementCallbacks)) l.clear();
    inputReceiver = null;
  }

  void visuals(boolean on) {
    boolean changed = on != visuals;
    visuals = on;
    if (changed) engagementCallbacks.forEach(this::sendEngagement);
  }

  void audio(boolean on) {
    boolean changed = on != audio;
    audio = on;
    if (changed) engagementCallbacks.forEach(this::sendEngagement);
  }

  /** The camera button: to the app's listeners, else the activity it set as the input receiver starts. Who heard it. */
  String camera() throws PendingIntent.CanceledException {
    if (!inputListeners.isEmpty()) {
      for (IBinder listener : inputListeners) {
        call(listener, INPUT_LISTENER, data -> parcelable(data, () -> data.writeInt(TOGGLE_APP_CAMERA)));
      }
      return inputListeners.size() + " listener" + (inputListeners.size() == 1 ? "" : "s");
    }
    PendingIntent receiver = inputReceiver;
    if (receiver == null) return null;
    receiver.send();
    return "the input receiver";
  }

  // Calls into the app's listeners, as their proxies write them.

  private void sendBattery(IBinder listener) {
    call(listener, BATTERY_LISTENER, data -> parcelable(data, () -> {
      data.writeInt(charging ? 1 : 0);
      data.writeInt(battery);
    }));
  }

  private void sendDeviceState(IBinder listener) {
    call(listener, STATE_LISTENER, data -> {
      data.writeInt(!connected ? DESTROYED : active ? ACTIVE : INACTIVE);
      data.writeInt(1);
      new Bundle().writeToParcel(data, 0);
    });
  }

  private void sendEngagement(IBinder callback) {
    call(callback, ENGAGEMENT_CALLBACK, data -> data.writeInt((visuals ? VISUALS_ON : 0) | (audio ? AUDIO_ON : 0)));
  }

  /** Allowed at once: the library then asks for the permissions on the phone, whose own prompt answers. */
  private void sendPermissionAllowed(IBinder callback) {
    Intent prompt = new Intent().setComponent(PERMISSION_PROMPT).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
    PendingIntent intent = PendingIntent.getActivity(app, 0, prompt, PendingIntent.FLAG_IMMUTABLE);
    call(callback, PERMISSION_CALLBACK, data -> {
      data.writeInt(ALLOWED);
      data.writeInt(1);
      intent.writeToParcel(data, 0);
    });
  }

  /** A stable AIDL parcelable that is not null: its size, itself included, before its fields. */
  private static void parcelable(Parcel data, Runnable fields) {
    data.writeInt(1);
    int start = data.dataPosition();
    data.writeInt(0);
    fields.run();
    int end = data.dataPosition();
    data.setDataPosition(start);
    data.writeInt(end - start);
    data.setDataPosition(end);
  }

  /** The first (and only) method of the app's listener. What it throws stays in its binder, as on a device. */
  private static void call(IBinder binder, String descriptor, Consumer<Parcel> arguments) {
    Parcel data = Parcel.obtain();
    Parcel reply = Parcel.obtain();
    try {
      data.writeInterfaceToken(descriptor);
      arguments.accept(data);
      binder.transact(IBinder.FIRST_CALL_TRANSACTION, data, reply, 0);
    } catch (RemoteException | RuntimeException e) {
      System.err.println("[apksim] glasses: the app's " + descriptor.substring(PLATFORM.length()) + " threw " + e);
    } finally {
      data.recycle();
      reply.recycle();
    }
  }

  private static boolean add(List<IBinder> listeners, IBinder binder) {
    if (binder == null || listeners.contains(binder)) return false;
    return listeners.add(binder);
  }

  /** IProjectedService. */
  private final class ProjectedService extends Binder {
    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(SERVICE);
        return true;
      }
      if (code != GET_INTERFACE_VERSION && (code < REGISTER_INPUT_LISTENER || code > CLEAR_INPUT_RECEIVER)) {
        return super.onTransact(code, data, reply, flags);
      }
      data.enforceInterface(SERVICE);
      IBinder told;
      switch (code) {
        case GET_INTERFACE_VERSION -> answer(reply, VERSION);
        case IS_DISPLAY_CAPABLE -> answer(reply, 1);
        case GET_AUDIO_DEVICE_IDS -> {
          if (reply != null) reply.writeNoException();
          if (reply != null) reply.writeIntArray(new int[0]);
        }
        case REGISTER_STATE_LISTENER -> {
          if (add(stateListeners, told = data.readStrongBinder())) sendDeviceState(told);
          done(reply);
        }
        case REGISTER_BATTERY_LISTENER -> {
          if (add(batteryListeners, told = data.readStrongBinder())) sendBattery(told);
          done(reply);
        }
        case LAUNCH_PERMISSION_REQUEST -> {
          System.err.println("[apksim] glasses: permissions asked for on the phone: " + permissions(data));
          told = data.readStrongBinder();
          permissionRequests++;
          if (told != null) sendPermissionAllowed(told);
          done(reply);
        }
        default -> {
          switch (code) {
            case REGISTER_INPUT_LISTENER -> add(inputListeners, data.readStrongBinder());
            case UNREGISTER_INPUT_LISTENER -> inputListeners.remove(data.readStrongBinder());
            case UNREGISTER_STATE_LISTENER -> stateListeners.remove(data.readStrongBinder());
            case UNREGISTER_BATTERY_LISTENER -> batteryListeners.remove(data.readStrongBinder());
            case ADD_WINDOW_FLAGS -> windowFlags |= data.readInt();
            case CLEAR_WINDOW_FLAGS -> windowFlags &= ~data.readInt();
            case SET_INPUT_RECEIVER -> inputReceiver = data.readInt() != 0 ? PendingIntent.CREATOR.createFromParcel(data) : null;
            case CLEAR_INPUT_RECEIVER -> inputReceiver = null;
            default -> { }  // FINISH_PERMISSION_REQUEST: nothing was put on the glasses for it
          }
          done(reply);
        }
      }
      return true;
    }

    private static void done(Parcel reply) {
      if (reply != null) reply.writeNoException();
    }

    private static void answer(Parcel reply, int value) {
      done(reply);
      if (reply != null) reply.writeInt(value);
    }
  }

  /** ProjectedPermissionRequestData's permissions. */
  private static List<String> permissions(Parcel data) {
    List<String> permissions = new ArrayList<>();
    if (data.readInt() == 0) return permissions;
    int start = data.dataPosition();
    int size = data.readInt();
    String[] values = size >= 8 ? data.createStringArray() : null;
    if (values != null) permissions.addAll(List.of(values));
    data.setDataPosition(start + size);
    return permissions;
  }

  /** IEngagementModeService: a callback hears the present state at once. */
  private final class EngagementService extends Binder {
    @Override
    protected boolean onTransact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (code == INTERFACE_TRANSACTION) {
        reply.writeString(ENGAGEMENT);
        return true;
      }
      if (code != GET_INTERFACE_VERSION && code != REGISTER_ENGAGEMENT_CALLBACK && code != UNREGISTER_ENGAGEMENT_CALLBACK) {
        return super.onTransact(code, data, reply, flags);
      }
      data.enforceInterface(ENGAGEMENT);
      switch (code) {
        case GET_INTERFACE_VERSION -> {
          reply.writeNoException();
          reply.writeInt(VERSION);
        }
        case REGISTER_ENGAGEMENT_CALLBACK -> {
          IBinder callback = data.readStrongBinder();
          if (add(engagementCallbacks, callback)) sendEngagement(callback);
        }
        default -> engagementCallbacks.remove(data.readStrongBinder());
      }
      return true;
    }
  }
}
