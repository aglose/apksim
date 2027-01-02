package dev.apksim;

import android.Manifest;
import android.app.Application;
import android.bluetooth.BluetoothA2dp;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothClass;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothHeadset;
import android.bluetooth.BluetoothProfile;
import android.content.Intent;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.media.MediaRouter;
import android.os.Handler;
import android.os.Looper;
import android.os.Parcel;
import android.os.ParcelUuid;
import android.text.TextUtils;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowBluetoothA2dp;
import org.robolectric.shadows.ShadowBluetoothDevice;
import org.robolectric.shadows.ShadowBluetoothHeadset;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * {@link ClassicDevices} on this engine: what apps are told goes out as broadcasts, the profile proxies list the devices,
 * AudioManager has them as outputs (an AudioDeviceCallback is told) and media is said to play there, and MediaRouter has
 * the route. The sound itself still comes from the computer. Serial sockets are {@link Rfcomm}'s. BLE peripherals are
 * something else ({@link dev.apksim.ble.Ble}).
 *
 * <p>Until a command pairs a device there is only an empty map, which each start clears and the lists of outputs ask.
 */
public final class ClassicBluetooth {
  private ClassicBluetooth() {}

  /** Hidden in the SDK. */
  private static final String ACTION_BATTERY_LEVEL_CHANGED = "android.bluetooth.device.action.BATTERY_LEVEL_CHANGED";
  private static final String EXTRA_BATTERY_LEVEL = "android.bluetooth.device.extra.BATTERY_LEVEL";
  /** AudioSystem's, hidden too. */
  private static final int DEVICE_OUT_BLUETOOTH_SCO_HEADSET = 0x20;
  private static final int DEVICE_OUT_BLUETOOTH_A2DP = 0x80;

  static final ClassicDevices DEVICES = new ClassicDevices(new Told());

  /** Whether a command paired a device at [address]. */
  public static boolean paired(String address) {
    return DEVICES.remote(address) != null;
  }

  /** AudioManager's object for each output: the same one for as long as it is there. */
  private static final Map<Integer, AudioDeviceInfo> infos = new ConcurrentHashMap<>();

  /** At the application's (a test's) start: nothing is paired. */
  static void reset(Application app) {
    boolean headphones = DEVICES.media() != null;
    DEVICES.clear();
    infos.clear();
    bound.clear();
    if (headphones) route(app);  // MediaRouter's statics outlive a test
  }

  /** What the stack and the audio service tell apps. */
  private static final class Told implements ClassicDevices.Stack {
    private static Application app() {
      return RuntimeEnvironment.getApplication();
    }

    @Override
    public boolean on() {
      return BluetoothAdapter.getDefaultAdapter().isEnabled();
    }

    @Override
    public void changed(ClassicDevices.Remote r) {
      ShadowBluetoothDevice s = Shadow.extract(device(r));
      s.setName(r.name());
      s.setType(BluetoothDevice.DEVICE_TYPE_CLASSIC);
      s.setBluetoothClass(ReflectionHelpers.callConstructor(BluetoothClass.class, ClassParameter.from(int.class, r.deviceClass())));
      s.setUuids(DEVICES.uuids(r).stream().map(ParcelUuid::new).toArray(ParcelUuid[]::new));
      s.setBatteryLevel(r.battery());  // -1 is BATTERY_LEVEL_UNKNOWN
      s.setConnected(r.connected());
      // Its getters without BLUETOOTH_CONNECT. The shadow looks at the device's API level; what counts is the app's target.
      s.setShouldThrowSecurityExceptions(app().getApplicationInfo().targetSdkVersion >= 31);
      s.setBondState(BluetoothDevice.BOND_BONDED);
    }

    @Override
    public void bond(ClassicDevices.Remote r, int from, int to) {
      BluetoothDevice device = device(r);
      ShadowBluetoothDevice s = Shadow.extract(device);
      s.setBondState(to);
      send(app(), new Intent(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
          .putExtra(BluetoothDevice.EXTRA_BOND_STATE, to)
          .putExtra(BluetoothDevice.EXTRA_PREVIOUS_BOND_STATE, from), device);
    }

    @Override
    public void link(ClassicDevices.Remote r, boolean up) {
      send(app(), new Intent(up ? BluetoothDevice.ACTION_ACL_CONNECTED : BluetoothDevice.ACTION_ACL_DISCONNECTED)
          .putExtra(BluetoothDevice.EXTRA_TRANSPORT, BluetoothDevice.TRANSPORT_BREDR), device(r));
    }

    @Override
    public void adapter(ClassicDevices.Remote r, int from, int to) {
      send(app(), new Intent(BluetoothAdapter.ACTION_CONNECTION_STATE_CHANGED)
          .putExtra(BluetoothAdapter.EXTRA_PREVIOUS_CONNECTION_STATE, from)
          .putExtra(BluetoothAdapter.EXTRA_CONNECTION_STATE, to), device(r));
    }

    @Override
    public void profile(ClassicDevices.Remote r, int profile, int from, int to) {
      send(app(), new Intent(profile == BluetoothProfile.A2DP ? BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED : BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED)
          .putExtra(BluetoothProfile.EXTRA_PREVIOUS_STATE, from)
          .putExtra(BluetoothProfile.EXTRA_STATE, to), device(r));
    }

    @Override
    public void battery(ClassicDevices.Remote r) {
      BluetoothDevice device = device(r);
      ShadowBluetoothDevice s = Shadow.extract(device);
      s.setBatteryLevel(r.battery());
      send(app(), new Intent(ACTION_BATTERY_LEVEL_CHANGED).putExtra(EXTRA_BATTERY_LEVEL, r.battery()), device);
    }

    @Override
    public void noisy() {
      app().sendBroadcast(new Intent(AudioManager.ACTION_AUDIO_BECOMING_NOISY));
    }

    @Override
    public void output(ClassicDevices.Output o, boolean added) {
      SystemBroadcasts.ShadowSimAudioManager.outputs(added, info(o));
      if (!added) infos.remove(o.id());
    }

    @Override
    public void routed() {
      route(app());
    }
  }

  /** As the stack sends them: to those who may hear of devices, BLUETOOTH_CONNECT from API 31. */
  private static void send(Application app, Intent intent, BluetoothDevice device) {
    if (app.getApplicationInfo().targetSdkVersion >= 31
        && app.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != android.content.pm.PackageManager.PERMISSION_GRANTED) return;
    app.sendBroadcast(intent.putExtra(BluetoothDevice.EXTRA_DEVICE, device));
  }

  /**
   * The framework MediaRouter's Bluetooth route, named after the headphones and selected, which AndroidX's MediaRouter
   * shows too; or none. AudioService says so with an AudioRoutesInfo, whose only constructor with a name is from a Parcel.
   */
  private static void route(Application app) {
    if (Looper.myLooper() != Looper.getMainLooper()) {  // removeBond() and disable() can be called on any; the callbacks are the main one's
      new Handler(Looper.getMainLooper()).post(() -> route(app));
      return;
    }
    AudioDeviceInfo to = media();
    MediaRouter router = app.getSystemService(MediaRouter.class);
    Object routes = ReflectionHelpers.getStaticField(MediaRouter.class, "sStatic");
    if (router == null || routes == null) return;
    Parcel p = Parcel.obtain();
    try {
      TextUtils.writeToParcel(to == null ? null : to.getProductName(), p, 0);
      p.writeInt(0);  // MAIN_SPEAKER
      p.setDataPosition(0);
      Class<?> type = Class.forName("android.media.AudioRoutesInfo", false, MediaRouter.class.getClassLoader());
      android.os.Parcelable.Creator<?> creator = ReflectionHelpers.getStaticField(type, "CREATOR");
      ReflectionHelpers.callInstanceMethod(routes, "updateAudioRoutes", new ClassParameter(type, creator.createFromParcel(p)));
      MediaRouter.RouteInfo selected = ReflectionHelpers.getField(routes, to == null ? "mDefaultAudioVideo" : "mBluetoothA2dpRoute");
      if (selected != null) router.selectRoute(MediaRouter.ROUTE_TYPE_LIVE_AUDIO, selected);
    } catch (ClassNotFoundException e) {
      throw new IllegalStateException(e);
    } finally {
      p.recycle();
    }
  }

  // ---------------------------------------------------------------- what the shadows ask

  private static BluetoothDevice device(ClassicDevices.Remote r) {
    return BluetoothAdapter.getDefaultAdapter().getRemoteDevice(r.address);
  }

  private static AudioDeviceInfo info(ClassicDevices.Output o) {
    return infos.computeIfAbsent(o.id(), id ->
        AudioDevices.make(id, o.profile() == ClassicDevices.A2DP ? DEVICE_OUT_BLUETOOTH_A2DP : DEVICE_OUT_BLUETOOTH_SCO_HEADSET, o.name(), o.address()));
  }

  /** removeBond(): false where DEVICE is none of these. */
  public static boolean forget(BluetoothDevice device) {
    return DEVICES.forget(device.getAddress());
  }

  /** The paired devices. */
  static List<BluetoothDevice> paired() {
    return DEVICES.all().stream().map(ClassicBluetooth::device).toList();
  }

  /** The headphones media plays on, or null. */
  static AudioDeviceInfo media() {
    ClassicDevices.Output o = DEVICES.media();
    return o == null ? null : info(o);
  }

  /** The outputs there are for calls, and with MEDIA those for media. */
  static List<AudioDeviceInfo> outputs(boolean media) {
    return DEVICES.outputs(media).stream().map(ClassicBluetooth::info).toList();
  }

  private record Bound(BluetoothProfile proxy, int profile, BluetoothProfile.ServiceListener listener) {}

  private static final List<Bound> bound = new CopyOnWriteArrayList<>();

  /** A proxy for PROFILE, handed to LISTENER on the main thread as the profile's service connects, which it does when Bluetooth is on. */
  static boolean proxy(BluetoothProfile.ServiceListener listener, int profile) {
    Class<? extends BluetoothProfile> type = profile == BluetoothProfile.A2DP ? BluetoothA2dp.class : BluetoothHeadset.class;
    Bound b = new Bound(Shadow.newInstanceOf(type), profile, listener);
    bound.add(b);
    if (BluetoothAdapter.getDefaultAdapter().isEnabled()) tell(b, true);
    return true;
  }

  static void close(BluetoothProfile proxy) {
    bound.removeIf(b -> b.proxy == proxy);
  }

  /** The adapter is on or off now: so are the profiles' services. */
  static void switched(boolean on) {
    for (Bound b : bound) tell(b, on);
  }

  private static void tell(Bound b, boolean connected) {
    new Handler(Looper.getMainLooper()).post(() -> {
      if (!bound.contains(b)) return;  // closed meanwhile
      if (connected) b.listener.onServiceConnected(b.profile, b.proxy);
      else b.listener.onServiceDisconnected(b.profile);
    });
  }

  private static List<BluetoothDevice> connectedFor(int profile, List<BluetoothDevice> tests) {
    dev.apksim.ble.Ble.enforceConnect("getConnectedDevices", RuntimeEnvironment.getApplication().getAttributionSource());
    List<BluetoothDevice> l = new ArrayList<>(DEVICES.connected(profile).stream().map(ClassicBluetooth::device).toList());
    for (BluetoothDevice d : tests) if (!l.contains(d)) l.add(d);
    return l;
  }

  private static boolean isConnected(int profile, BluetoothDevice device) {
    dev.apksim.ble.Ble.enforceConnect("getConnectionState", RuntimeEnvironment.getApplication().getAttributionSource());
    return device != null && DEVICES.connected(device.getAddress(), profile);
  }

  private static List<BluetoothDevice> matching(int profile, int[] states, List<BluetoothDevice> tests) {
    boolean wanted = Arrays.stream(states).anyMatch(s -> s == BluetoothProfile.STATE_CONNECTED);
    return wanted ? connectedFor(profile, tests) : tests;
  }

  /** The proxies' answers: the devices connected here, and any a test gave Robolectric's shadow. */
  @Implements(BluetoothA2dp.class)
  public static class ShadowSimBluetoothA2dp extends ShadowBluetoothA2dp {
    @Implementation
    @Override
    protected List<BluetoothDevice> getConnectedDevices() {
      return connectedFor(BluetoothProfile.A2DP, super.getConnectedDevices());
    }

    @Implementation
    @Override
    protected List<BluetoothDevice> getDevicesMatchingConnectionStates(int[] states) {
      return matching(BluetoothProfile.A2DP, states, super.getDevicesMatchingConnectionStates(states));
    }

    @Implementation
    @Override
    protected int getConnectionState(BluetoothDevice device) {
      return isConnected(BluetoothProfile.A2DP, device) ? BluetoothProfile.STATE_CONNECTED : super.getConnectionState(device);
    }
  }

  @Implements(BluetoothHeadset.class)
  public static class ShadowSimBluetoothHeadset extends ShadowBluetoothHeadset {
    @Implementation
    @Override
    protected List<BluetoothDevice> getConnectedDevices() {
      return connectedFor(BluetoothProfile.HEADSET, super.getConnectedDevices());
    }

    @Implementation
    @Override
    protected List<BluetoothDevice> getDevicesMatchingConnectionStates(int[] states) {
      return matching(BluetoothProfile.HEADSET, states, super.getDevicesMatchingConnectionStates(states));
    }

    @Implementation
    @Override
    protected int getConnectionState(BluetoothDevice device) {
      return isConnected(BluetoothProfile.HEADSET, device) ? BluetoothProfile.STATE_CONNECTED : super.getConnectionState(device);
    }
  }
}
