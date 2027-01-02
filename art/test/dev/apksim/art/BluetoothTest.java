package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Objects;

import static dev.apksim.art.Bluetooth.*;
import static dev.apksim.art.BleAdvertising.*;

/** The simulated controller and scanner driven through the same guest calls an APK makes. */
public final class BluetoothTest {
  private static final String CONNECT = "android.permission.BLUETOOTH_CONNECT", SCAN = "android.permission.BLUETOOTH_SCAN";
  private static final String ADVERTISE = "android.permission.BLUETOOTH_ADVERTISE";
  private static final String FINE = "android.permission.ACCESS_FINE_LOCATION";
  private static final String ADDRESS = "C0:FF:EE:00:18:0D";
  private static final String FILTERED = "(Ljava/util/List;" + BleScanner.SETTINGS + BleScanner.CALLBACK + ")V";
  private static final String SINGLE = "(" + BleScanner.CALLBACK + ")V";
  private static long now = 1000;

  private static void expect(Object expected, Object actual) {
    if (!Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static void denied(Vm vm, Runnable action) {
    try { action.run(); throw new AssertionError("expected SecurityException"); }
    catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/SecurityException;")) throw t; }
  }

  private static void drain(Vm vm) {
    for (int i = 0; i < 100; i++) if (!vm.framework.loopers.dispatch(now)) return;
    throw new AssertionError("BLE scanner did not yield");
  }

  private static final class Callback implements Dynamic.Target {
    final Obj peer = new Obj(BleScanner.CALLBACK);
    final List<Integer> events = new ArrayList<>();
    final List<Object> results = new ArrayList<>();
    Callback() { peer.data = this; }

    public boolean matches(String key) { return key.startsWith("on"); }
    public Object call(Vm vm, String key, Object[] words) {
      expect(vm.framework.loopers.mainLooper(), vm.framework.loopers.looper());
      if (key.startsWith("onScanResult")) {
        events.add((int) words[1]);
        results.add(words[2]);
      } else if (key.startsWith("onScanFailed")) events.add(-(int) words[1]);
      else if (key.startsWith("onBatchScanResults")) results.addAll((List<?>) words[1]);
      else throw new AssertionError(key);
      return null;
    }
  }

  private static Object settings(Vm vm, int type, long delay) {
    Object builder = vm.construct(BleScanner.BUILDER);
    vm.call(builder, "setCallbackType", "(I)" + BleScanner.BUILDER, type);
    vm.call(builder, "setReportDelay", "(J)" + BleScanner.BUILDER, delay);
    return vm.call(builder, "build", "()" + BleScanner.SETTINGS);
  }

  private static void profile(Vm vm, Object adapter) {
    Object context = vm.allocate("Landroid/content/Context;");
    String bind = "(Landroid/content/Context;" + LISTENER + "I)Z";
    String close = "(I" + PROFILE + ")V";
    List<Object> calls = new ArrayList<>();
    Obj listener = new Obj(LISTENER);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onService"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        expect(2, words[1]);
        if (key.equals("onServiceConnected(I" + PROFILE + ")V")) {
          expect(true, guest.isInstance(words[2], AUDIO) && guest.isInstance(words[2], PROFILE));
          calls.add(words[2]);
        } else if (key.equals("onServiceDisconnected(I)V")) calls.add("off");
        else throw new AssertionError(key);
        return null;
      }
    };
    expect(0, vm.call(adapter, "getProfileProxy", bind, context, listener, -1));
    expect(0, vm.call(adapter, "getProfileProxy", bind, context, null, 2));
    expect(1, vm.call(adapter, "getProfileProxy", bind, context, listener, 2));
    expect(0, calls.size());
    drain(vm);
    expect(1, calls.size());
    Object proxy = calls.get(0);
    denied(vm, () -> vm.call(proxy, "getConnectedDevices", "()Ljava/util/List;"));
    vm.framework.context.permissions.answer(List.of(CONNECT), true);
    Object peer = vm.call(adapter, "getRemoteDevice", "(" + STRING + ")" + DEVICE, ADDRESS);
    expect(List.of(), vm.call(proxy, "getConnectedDevices", "()Ljava/util/List;"));
    expect(List.of(), vm.call(proxy, "getDevicesMatchingConnectionStates", "([I)Ljava/util/List;", new int[]{2}));
    expect(0, vm.call(proxy, "getConnectionState", "(" + DEVICE + ")I", peer));
    expect(0, vm.call(proxy, "isA2dpPlaying", "(" + DEVICE + ")Z", peer));
    command(vm, "off");
    expect(1, vm.call(adapter, "getProfileProxy", bind, context, listener, 2));
    drain(vm);
    expect(List.of(proxy, "off"), calls);
    command(vm, "on");
    drain(vm);
    expect(4, calls.size());
    expect(proxy, calls.get(2));
    expect(false, proxy == calls.get(3));
    command(vm, "off");
    vm.call(adapter, "closeProfileProxy", close, 2, proxy);
    vm.call(adapter, "closeProfileProxy", close, 2, calls.get(3));
    command(vm, "on");
    drain(vm);
    expect(4, calls.size()); // no stale disconnect or reconnect after close
  }

  /** Headphones and a serial device (ClassicDevices). BLUETOOTH_CONNECT is granted by now. */
  private static void classic(Vm vm, Object adapter) throws Exception {
    String peer = "00:11:22:33:44:55", serial = "00001101-0000-1000-8000-00805f9b34fb", device = "(" + DEVICE + ")I";
    List<Object> proxies = new ArrayList<>();
    Obj listener = new Obj(LISTENER);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onService"); }
      public Object call(Vm guest, String key, Object[] words) { expect(1, words[1]); proxies.add(words[2]); return null; }
    };
    Object context = vm.allocate("Landroid/content/Context;");
    expect(1, vm.call(adapter, "getProfileProxy", "(Landroid/content/Context;" + LISTENER + "I)Z", context, listener, 1));
    drain(vm);
    Object headset = proxies.get(0);
    expect(true, vm.isInstance(headset, HEADSET));
    expect("ok (connected)", command(vm, "connect " + peer + " battery=70 uuids=1101 name=Swim Buds"));
    Object buds = ((java.util.Set<?>) vm.call(adapter, "getBondedDevices", "()Ljava/util/Set;")).iterator().next();
    expect("Swim Buds", vm.call(buds, "getName", "()" + STRING));
    expect(1, vm.call(buds, "getType", "()I"));
    expect(0x418, vm.call(vm.call(buds, "getBluetoothClass", "()" + ClassicPeers.CLASS), "getDeviceClass", "()I"));
    expect(2, vm.call(headset, "getConnectionState", device, buds));
    expect(2, vm.call(adapter, "getProfileConnectionState", "(I)I", 2));
    Object audio = vm.framework.context.instance(Sound.MANAGER);
    List<?> calls = (List<?>) vm.call(audio, "getAvailableCommunicationDevices", "()Ljava/util/List;");
    Object sco = calls.get(calls.size() - 1);
    expect(7, vm.call(sco, "getType", "()I"));
    expect(1, vm.call(audio, "setCommunicationDevice", "(" + Sound.DEVICE + ")Z", sco));
    expect(sco, vm.call(audio, "getCommunicationDevice", "()" + Sound.DEVICE));

    Object socket = vm.call(buds, "createRfcommSocketToServiceRecord", "(Ljava/util/UUID;)" + ClassicPeers.SOCKET, java.util.UUID.fromString(serial));
    vm.call(socket, "connect", "()V");
    command(vm, "rfcomm send " + peer + " 6162");
    var in = (java.io.InputStream) vm.call(socket, "getInputStream", "()Ljava/io/InputStream;");
    expect("ab", new String(in.readNBytes(2), java.nio.charset.StandardCharsets.US_ASCII));
    expect("1 socket; 1 " + peer + " " + serial, command(vm, "rfcomm"));
    command(vm, "off");
    expect("0 sockets", command(vm, "rfcomm"));
    try { in.read(); throw new AssertionError("read after the link's end"); } catch (java.io.IOException ended) { }
    expect(false, sco.equals(vm.call(audio, "getCommunicationDevice", "()" + Sound.DEVICE)));
    expect("error: Bluetooth is off (bluetooth on)", command(vm, "connect " + peer));
    command(vm, "on");
    expect("1 device; " + peer + " \"Swim Buds\" disconnected", command(vm, "devices"));
    expect(1, vm.call(buds, "removeBond", "()Z"));
    expect("0 devices", command(vm, "devices"));
    vm.call(adapter, "closeProfileProxy", "(I" + PROFILE + ")V", 1, headset);
    drain(vm);
  }

  /** MediaRouter and MediaRouter2 follow connected Bluetooth headphones, with callbacks on the main thread. */
  private static void mediaRouters(Apk apk) {
    String rType = Sound.ROUTER, infoType = rType.replace(";", "$RouteInfo;"), cbType = rType.replace(";", "$Callback;");
    String r2Type = Sound.ROUTER2, info2Type = "Landroid/media/MediaRoute2Info;", ctrlType = r2Type.replace(";", "$RoutingController;");
    String rcb2Type = r2Type.replace(";", "$RouteCallback;"), ccb2Type = r2Type.replace(";", "$ControllerCallback;"),
        tcb2Type = r2Type.replace(";", "$TransferCallback;"), prefType = "Landroid/media/RouteDiscoveryPreference;",
        prefBuilder = prefType.replace(";", "$Builder;");
    String p1 = "00:11:22:33:44:55", p2 = "00:11:22:33:44:66";

    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.framework.manifest = apk.manifest();
    vm.networkAllowed = vm.network = false;
    vm.framework.clock = () -> now;
    vm.framework.launch("Landroid/app/Activity;");
    Object router = vm.framework.context.instance(rType);
    Object initial = vm.call(router, "getSelectedRoute", "(I)" + infoType, 1);
    expect("Phone", vm.call(initial, "getName", "()Ljava/lang/CharSequence;").toString());
    expect(2, vm.call(initial, "getDeviceType", "()I"));
    expect(1, vm.call(router, "getRouteCount", "()I"));

    List<String> events = new ArrayList<>(), videoEvents = new ArrayList<>();
    Obj audioCb = new Obj(cbType);
    audioCb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onRoute"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        if (key.startsWith("onRouteAdded(")) events.add("add:" + guest.call(words[2], "getName", "()Ljava/lang/CharSequence;"));
        else if (key.startsWith("onRouteRemoved(")) events.add("rem:" + guest.call(words[2], "getName", "()Ljava/lang/CharSequence;"));
        else if (key.startsWith("onRouteChanged(")) events.add("chg:" + guest.call(words[2], "getName", "()Ljava/lang/CharSequence;"));
        else if (key.startsWith("onRouteSelected(")) events.add("sel:" + guest.call(words[3], "getName", "()Ljava/lang/CharSequence;") + ":" + words[2]);
        else if (key.startsWith("onRouteUnselected(")) events.add("unsel:" + guest.call(words[3], "getName", "()Ljava/lang/CharSequence;") + ":" + words[2]);
        return null;
      }
    };
    Obj videoCb = new Obj(cbType);
    videoCb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onRoute"); }
      public Object call(Vm guest, String key, Object[] words) { videoEvents.add(key); return null; }
    };
    vm.call(router, "addCallback", "(I" + cbType + ")V", 1, audioCb);
    vm.call(router, "addCallback", "(I" + cbType + ")V", 2, videoCb);

    Object router2 = vm.callStatic(r2Type, "getInstance", "(Landroid/content/Context;)" + r2Type, vm.framework.app);
    Object sys = vm.call(router2, "getSystemController", "()" + ctrlType);
    Object speaker2 = ((List<?>) vm.call(sys, "getSelectedRoutes", "()Ljava/util/List;")).get(0);
    expect("Phone", vm.call(speaker2, "getName", "()Ljava/lang/CharSequence;").toString());
    expect(List.of(), vm.call(sys, "getTransferableRoutes", "()Ljava/util/List;"));

    List<String> r2Events = new ArrayList<>();
    Obj r2Cb = new Obj(rcb2Type);
    r2Cb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onRoutes"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        List<?> list = guest.bridge.elements(words[1], Object.class);
        List<String> names = new ArrayList<>();
        for (Object item : list) names.add(guest.call(item, "getName", "()Ljava/lang/CharSequence;").toString());
        r2Events.add(key.substring(0, key.indexOf('(')) + ":" + names);
        return null;
      }
    };
    Obj c2Cb = new Obj(ccb2Type);
    c2Cb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.equals("onControllerUpdated(" + ctrlType + ")V"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        List<?> sel = (List<?>) guest.call(words[1], "getSelectedRoutes", "()Ljava/util/List;");
        r2Events.add("ctrl:" + guest.call(sel.get(0), "getName", "()Ljava/lang/CharSequence;"));
        return null;
      }
    };
    Obj t2Cb = new Obj(tcb2Type);
    t2Cb.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onTransfer("); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        r2Events.add("xfer");
        return null;
      }
    };
    Object pb = vm.construct(prefBuilder, "(Ljava/util/List;Z)V", List.of("android.media.route.feature.LIVE_AUDIO"), 0);
    Object pref = vm.call(pb, "build", "()" + prefType);
    Object mainExec = vm.framework.loopers.mainExecutor();
    vm.call(router2, "registerRouteCallback", "(Ljava/util/concurrent/Executor;" + rcb2Type + prefType + ")V", mainExec, r2Cb, pref);
    vm.call(router2, "registerControllerCallback", "(Ljava/util/concurrent/Executor;" + ccb2Type + ")V", mainExec, c2Cb);
    vm.call(router2, "registerTransferCallback", "(Ljava/util/concurrent/Executor;" + tcb2Type + ")V", mainExec, t2Cb);
    drain(vm);
    expect(List.of("onRoutesUpdated:[Phone]"), r2Events);
    r2Events.clear();

    // Connect first headphones.
    expect("ok (connected)", command(vm, "connect " + p1 + " name=Buds"));
    expect(List.of(), events);
    drain(vm);
    expect(List.of("add:Buds", "unsel:Phone:1", "sel:Buds:1"), events);
    expect(List.of(), videoEvents);
    Object sel = vm.call(router, "getSelectedRoute", "(I)" + infoType, 1);
    expect("Buds", vm.call(sel, "getName", "()Ljava/lang/CharSequence;").toString());
    expect(3, vm.call(sel, "getDeviceType", "()I"));
    expect(1, vm.call(sel, "getSupportedTypes", "()I"));
    expect("Phone", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 2), "getName", "()Ljava/lang/CharSequence;").toString());
    expect("Phone", vm.call(vm.call(router, "getDefaultRoute", "()" + infoType), "getName", "()Ljava/lang/CharSequence;").toString());
    expect(2, vm.call(router, "getRouteCount", "()I"));

    Object buds2 = ((List<?>) vm.call(sys, "getSelectedRoutes", "()Ljava/util/List;")).get(0);
    expect("Buds", vm.call(buds2, "getName", "()Ljava/lang/CharSequence;").toString());
    expect(8, vm.call(buds2, "getType", "()I"));
    expect(1, vm.call(buds2, "isSystemRoute", "()Z"));
    expect(true, ((String) vm.call(buds2, "getId", "()" + STRING)).endsWith(":" + p1));
    expect(List.of(speaker2), vm.call(sys, "getTransferableRoutes", "()Ljava/util/List;"));
    Object session = vm.call(sys, "getRoutingSessionInfo", "()Landroid/media/RoutingSessionInfo;");
    expect(List.of(vm.call(buds2, "getId", "()" + STRING)), vm.call(session, "getSelectedRoutes", "()Ljava/util/List;"));
    expect(List.of(vm.call(speaker2, "getId", "()" + STRING)), vm.call(session, "getTransferableRoutes", "()Ljava/util/List;"));
    expect(List.of("onRoutesAdded:[Buds]", "onRoutesUpdated:[Phone, Buds]", "ctrl:Buds"), r2Events);

    // MediaRouter2 transferTo and setRouteVolume.
    r2Events.clear();
    vm.call(router2, "transferTo", "(" + info2Type + ")V", speaker2);
    drain(vm);
    expect(List.of("xfer", "ctrl:Phone"), r2Events);
    expect(List.of(speaker2), vm.call(sys, "getSelectedRoutes", "()Ljava/util/List;"));
    expect(List.of(buds2), vm.call(sys, "getTransferableRoutes", "()Ljava/util/List;"));
    vm.call(router2, "setRouteVolume", "(" + info2Type + "I)V", buds2, 9);
    Object audio = vm.framework.context.instance(Sound.MANAGER);
    expect(9, vm.call(audio, "getStreamVolume", "(I)I", 3));
    vm.call(router2, "transferTo", "(" + info2Type + ")V", buds2);
    drain(vm);

    // Connect a second pair, then disconnect it: route updates to Pro, then back to Buds.
    events.clear();
    r2Events.clear();
    expect("ok (connected)", command(vm, "connect " + p2 + " name=Pro"));
    drain(vm);
    expect(List.of("chg:Pro"), events);
    expect("Pro", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());
    expect(2, vm.call(router, "getRouteCount", "()I"));
    expect("Pro", vm.call(((List<?>) vm.call(sys, "getSelectedRoutes", "()Ljava/util/List;")).get(0), "getName", "()Ljava/lang/CharSequence;").toString());
    expect(List.of("onRoutesRemoved:[Buds]", "onRoutesAdded:[Pro]", "onRoutesUpdated:[Phone, Pro]", "ctrl:Pro"), r2Events);

    events.clear();
    expect("ok (disconnected)", command(vm, "disconnect " + p2));
    drain(vm);
    expect(List.of("chg:Buds"), events);
    expect("Buds", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());

    // Removing a selected UserRouteInfo falls back to connected Bluetooth rather than speaker.
    Object cat = vm.call(router, "createRouteCategory", "(Ljava/lang/CharSequence;Z)Landroid/media/MediaRouter$RouteCategory;", "Cast", 0);
    Object user = vm.call(router, "createUserRoute", "(Landroid/media/MediaRouter$RouteCategory;)Landroid/media/MediaRouter$UserRouteInfo;", cat);
    vm.call(user, "setName", "(Ljava/lang/CharSequence;)V", "TV");
    vm.call(router, "addUserRoute", "(Landroid/media/MediaRouter$UserRouteInfo;)V", user);
    vm.call(router, "selectRoute", "(I" + infoType + ")V", 8388608, user);
    expect("TV", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 8388608), "getName", "()Ljava/lang/CharSequence;").toString());
    expect("Buds", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());
    vm.call(router, "removeUserRoute", "(Landroid/media/MediaRouter$UserRouteInfo;)V", user);
    expect("Buds", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());

    // Turning Bluetooth off removes the route and re-selects speaker.
    events.clear();
    r2Events.clear();
    expect("ok (off)", command(vm, "off"));
    drain(vm);
    expect(List.of("unsel:Buds:1", "sel:Phone:1", "rem:Buds"), events);
    expect("Phone", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());
    expect(1, vm.call(router, "getRouteCount", "()I"));
    expect(List.of(speaker2), vm.call(sys, "getSelectedRoutes", "()Ljava/util/List;"));
    expect(List.of(), vm.call(sys, "getTransferableRoutes", "()Ljava/util/List;"));
    expect(List.of("onRoutesRemoved:[Buds]", "onRoutesUpdated:[Phone]", "ctrl:Phone"), r2Events);

    // Bluetooth.forget() clears connected routes between shared-VM tests.
    command(vm, "on");
    expect("ok (connected)", command(vm, "connect " + p1 + " name=Left"));
    drain(vm);
    expect("Left", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());
    Bluetooth.forget(vm);
    drain(vm);
    expect("Phone", vm.call(vm.call(router, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());
    expect(1, vm.call(router, "getRouteCount", "()I"));
    expect(List.of(speaker2), vm.call(sys, "getSelectedRoutes", "()Ljava/util/List;"));

    // Headphones connected BEFORE MediaRouter / MediaRouter2 are first instantiated are already selected.
    Vm early = new Vm(apk.files(), apk.manifest().packageName());
    early.framework.manifest = apk.manifest();
    early.networkAllowed = early.network = false;
    early.framework.clock = () -> now;
    early.framework.launch("Landroid/app/Activity;");
    expect("ok (connected)", command(early, "connect " + p1 + " name=Early"));
    Object earlyRouter = early.framework.context.instance(rType);
    Object earlySel = early.call(earlyRouter, "getSelectedRoute", "(I)" + infoType, 1);
    expect("Early", early.call(earlySel, "getName", "()Ljava/lang/CharSequence;").toString());
    expect(3, early.call(earlySel, "getDeviceType", "()I"));
    expect(2, early.call(earlyRouter, "getRouteCount", "()I"));
    Object earlyRouter2 = early.callStatic(r2Type, "getInstance", "(Landroid/content/Context;)" + r2Type, early.framework.app);
    Object earlySys = early.call(earlyRouter2, "getSystemController", "()" + ctrlType);
    Object earlyBt2 = ((List<?>) early.call(earlySys, "getSelectedRoutes", "()Ljava/util/List;")).get(0);
    expect("Early", early.call(earlyBt2, "getName", "()Ljava/lang/CharSequence;").toString());
    expect(8, early.call(earlyBt2, "getType", "()I"));
    Bluetooth.forget(early);
    drain(early);
    expect("Phone", early.call(early.call(earlyRouter, "getSelectedRoute", "(I)" + infoType, 1), "getName", "()Ljava/lang/CharSequence;").toString());
    expect("Phone", early.call(((List<?>) early.call(earlySys, "getSelectedRoutes", "()Ljava/util/List;")).get(0), "getName", "()Ljava/lang/CharSequence;").toString());
  }

  private static void advertising(Vm vm, Object adapter, Object scanner, Object uuid, Object filter) {
    Object advertiser = vm.call(adapter, "getBluetoothLeAdvertiser", "()" + BleAdvertising.ADVERTISER);
    String start = "(" + BleAdvertising.SETTINGS + BleAdvertising.DATA + BleAdvertising.CALLBACK + ")V";
    List<Integer> calls = new ArrayList<>();
    Obj listener = new Obj(BleAdvertising.CALLBACK);
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("onStart"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        calls.add(key.startsWith("onStartSuccess") ? 0 : (int) words[1]);
        return null;
      }
    };
    Object builder = vm.construct(BleAdvertising.BUILDER);
    vm.call(builder, "setTimeout", "(I)" + BleAdvertising.BUILDER, 1500);
    Object settings = vm.call(builder, "build", "()" + BleAdvertising.SETTINGS);
    Object db = vm.construct(BleAdvertising.DATA_BUILDER);
    vm.call(db, "addServiceUuid", "(" + Binders.UUID + ")" + BleAdvertising.DATA_BUILDER, uuid);
    vm.call(db, "setIncludeDeviceName", "(Z)" + BleAdvertising.DATA_BUILDER, 1);
    Object data = vm.call(db, "build", "()" + BleAdvertising.DATA);
    denied(vm, () -> vm.call(advertiser, "startAdvertising", start, settings, data, listener));
    vm.framework.context.permissions.answer(List.of(ADVERTISE), true);
    vm.call(adapter, "setName", "(" + STRING + ")Z", "TestRadio");
    Callback nearby = new Callback();
    vm.call(scanner, "startScan", FILTERED, List.of(filter), settings(vm, 6, 0), nearby.peer);
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    expect(0, calls.size());
    drain(vm);
    expect(List.of(0), calls);
    expect(List.of(2), nearby.events);
    Object packet = vm.call(nearby.results.get(0), "getScanRecord", "()" + BleScanner.RECORD);
    expect("TestRadio", vm.call(packet, "getDeviceName", "()" + STRING));
    byte[] bytes = (byte[]) vm.call(packet, "getBytes", "()[B");
    expect("02010603030d180a0954657374526164696f", java.util.HexFormat.of().formatHex(bytes));
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    drain(vm);
    expect(List.of(0, 3), calls); // callback already advertising
    now += 1500;
    drain(vm);
    expect(List.of(2, 4), nearby.events); // disappeared at the timeout
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    drain(vm);
    vm.call(advertiser, "stopAdvertising", "(" + BleAdvertising.CALLBACK + ")V", listener);
    drain(vm);
    expect(List.of(2, 4, 2, 4), nearby.events);
    vm.call(adapter, "setName", "(" + STRING + ")Z", "x".repeat(40));
    vm.call(advertiser, "startAdvertising", start, settings, data, listener);
    drain(vm);
    expect(List.of(0, 3, 0, 1), calls); // payload exceeds 31 bytes
    vm.call(scanner, "stopScan", SINGLE, nearby.peer);
  }

  private static void extended(Vm vm, Object adapter, Object scanner, Object uuid) {
    command(vm, "off");
    expect(0, vm.call(adapter, "getLeMaximumAdvertisingDataLength", "()I"));
    command(vm, "on");
    ble(vm, "remove all");
    expect(1, vm.call(adapter, "isLeExtendedAdvertisingSupported", "()Z"));
    expect(1650, vm.call(adapter, "getLeMaximumAdvertisingDataLength", "()I"));
    Object advertiser = vm.call(adapter, "getBluetoothLeAdvertiser", "()" + ADVERTISER);
    String start = "(" + BleParameters.TYPE + DATA + DATA + PERIODIC + DATA + "II" + SET_CALLBACK + HANDLER + ")V";
    Obj listener = new Obj(SET_CALLBACK);
    List<String> events = new ArrayList<>();
    List<Object> sets = new ArrayList<>();
    listener.data = new Dynamic.Target() {
      public boolean matches(String key) { return key.startsWith("on"); }
      public Object call(Vm guest, String key, Object[] words) {
        expect(guest.framework.loopers.mainLooper(), guest.framework.loopers.looper());
        String name = key.substring(0, key.indexOf('('));
        if (name.equals("onAdvertisingSetStarted")) {
          expect(-7, words[2]);
          sets.add(words[1]);
        }
        expect(sets.get(sets.size() - 1), words[1]);
        events.add(name + (words.length > 2 ? ":" + words[words.length - 1] : ""));
        return null;
      }
    };
    Object handler = vm.construct(HANDLER);
    Object pb = vm.construct(BleParameters.BUILDER);
    vm.call(pb, "setSecondaryPhy", "(I)" + BleParameters.BUILDER, 2);
    vm.call(pb, "setIncludeTxPower", "(Z)" + BleParameters.BUILDER, 1);
    Object params = vm.call(pb, "build", "()" + BleParameters.TYPE);
    vm.call(pb, "setSecondaryPhy", "(I)" + BleParameters.BUILDER, 3);
    expect(2, vm.call(params, "getSecondaryPhy", "()I"));
    Object db = vm.construct(DATA_BUILDER);
    byte[] payload = new byte[48];
    payload[1] = 91;
    vm.call(db, "addManufacturerData", "(I[B)" + DATA_BUILDER, 0x1234, payload);
    vm.call(db, "addServiceData", "(" + Binders.UUID + "[B)" + DATA_BUILDER, uuid, new byte[]{42});
    Object data = vm.call(db, "build", "()" + DATA);
    payload[1] = 0;
    Callback legacy = new Callback(), nearby = new Callback(), coded = new Callback();
    vm.call(scanner, "startScan", SINGLE, legacy.peer);
    Object sb = vm.construct(BleScanner.BUILDER);
    vm.call(sb, "setLegacy", "(Z)" + BleScanner.BUILDER, 0);
    vm.call(scanner, "startScan", FILTERED, null, vm.call(sb, "build", "()" + BleScanner.SETTINGS), nearby.peer);
    vm.call(sb, "setPhy", "(I)" + BleScanner.BUILDER, 3);
    vm.call(scanner, "startScan", FILTERED, null, vm.call(sb, "build", "()" + BleScanner.SETTINGS), coded.peer);
    Runnable begin = () -> vm.call(advertiser, "startAdvertisingSet", start, params, data, null, null, null, 0, 2, listener, handler);
    vm.framework.context.permissions.special(ADVERTISE, false);
    denied(vm, begin);
    vm.framework.context.permissions.special(ADVERTISE, true);
    begin.run();
    expect(List.of(), events);
    drain(vm);
    expect(List.of("onAdvertisingSetStarted:0"), events);
    expect(List.of(), legacy.events);
    expect(List.of(), coded.events);
    expect(List.of(1), nearby.events);
    Object set = sets.get(0), result = nearby.results.get(0);
    try { begin.run(); throw new AssertionError("reused callback"); }
    catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) throw t; }
    expect(0, vm.call(result, "isLegacy", "()Z"));
    expect(2, vm.call(result, "getSecondaryPhy", "()I"));
    expect(-7, vm.call(result, "getTxPower", "()I"));
    expect(true, (int) vm.call(result, "getAdvertisingSid", "()I") < 16);
    Object record = vm.call(result, "getScanRecord", "()" + BleScanner.RECORD);
    expect(57, ((byte[]) vm.call(record, "getBytes", "()[B")).length);
    expect(42, (int) ((byte[]) vm.call(record, "getServiceData", "(" + Binders.UUID + ")[B", uuid))[0]);
    byte[] copy = (byte[]) vm.call(record, "getManufacturerSpecificData", "(I)[B", 0x1234);
    expect(91, (int) copy[1]);
    copy[1] = 0;
    Object companies = vm.call(record, "getManufacturerSpecificData", "()Landroid/util/SparseArray;");
    expect(91, (int) ((byte[]) vm.call(companies, "get", "(I)Ljava/lang/Object;", 0x1234))[1]);
    now += 100;
    drain(vm);
    now += 100;
    drain(vm);
    expect(List.of(1, 1), nearby.events);
    expect("onAdvertisingEnabled:0", events.get(1)); // Event budget disables, but retains the set.
    vm.call(set, "setAdvertisingData", "(" + DATA + ")V", (Object) null);
    vm.call(set, "enableAdvertising", "(ZII)V", 1, 5, 0);
    drain(vm);
    expect("onAdvertisingDataSet:0", events.get(2));
    expect(3, nearby.results.size());
    Object empty = vm.call(nearby.results.get(2), "getScanRecord", "()" + BleScanner.RECORD);
    expect(null, vm.call(empty, "getManufacturerSpecificData", "(I)[B", 0x1234));
    now += 50;
    drain(vm);
    expect("onAdvertisingEnabled:0", events.get(4));
    vm.call(advertiser, "stopAdvertisingSet", "(" + SET_CALLBACK + ")V", listener);
    drain(vm);
    expect("onAdvertisingSetStopped", events.get(5));
    vm.call(set, "enableAdvertising", "(ZII)V", 1, 0, 0);
    now += 200;
    drain(vm);
    expect(6, events.size()); // stale handle cannot revive the set
    expect(3, nearby.results.size());
    Object large = vm.construct(DATA_BUILDER);
    for (int i = 0; i < 7; i++)
      vm.call(large, "addManufacturerData", "(I[B)" + DATA_BUILDER, i, new byte[i == 6 ? 110 : 252]);
    Object exact = vm.call(large, "build", "()" + DATA);
    vm.call(large, "addManufacturerData", "(I[B)" + DATA_BUILDER, 6, new byte[111]);
    Object huge = vm.call(large, "build", "()" + DATA);
    String shortStart = "(" + BleParameters.TYPE + DATA + DATA + PERIODIC + DATA + SET_CALLBACK + ")V";
    try {
      vm.call(advertiser, "startAdvertisingSet", shortStart, params, huge, null, null, null, listener);
      throw new AssertionError("accepted an oversized set");
    } catch (Vm.Thrown t) { if (!vm.isInstance(t.value, "Ljava/lang/IllegalArgumentException;")) throw t; }
    vm.call(advertiser, "startAdvertisingSet", shortStart, params, exact, null, null, null, listener);
    drain(vm);
    Object full = vm.call(nearby.results.get(3), "getScanRecord", "()" + BleScanner.RECORD);
    expect(1650, ((byte[]) vm.call(full, "getBytes", "()[B")).length);
    vm.call(sets.get(1), "setAdvertisingData", "(" + DATA + ")V", exact);
    drain(vm);
    expect("onAdvertisingDataSet:1", events.get(7)); // Enabled updates are limited to 251 bytes.
    vm.call(advertiser, "stopAdvertisingSet", "(" + SET_CALLBACK + ")V", listener);
    drain(vm);
    begin.run();
    command(vm, "off");
    drain(vm);
    expect(9, events.size()); // radio shutdown invalidates pending starts
    command(vm, "on");
  }

  public static void main(String[] args) throws Exception {
    Apk apk = Apk.read(Path.of("testapks/platform-fixture/platform-fixture.apk"));
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.framework.manifest = apk.manifest();
    vm.networkAllowed = vm.network = false;
    vm.framework.clock = () -> now;
    for (String permission : List.of(CONNECT, SCAN, ADVERTISE, FINE))
      vm.framework.manifest.startTag("uses-permission", Map.of("android:name", permission));
    Permissions permissions = vm.framework.context.permissions;
    Object manager = vm.framework.context.instance(MANAGER);
    Object adapter = vm.call(manager, "getAdapter", "()" + ADAPTER);
    expect(true, adapter != null && adapter == vm.callStatic(ADAPTER, "getDefaultAdapter", "()" + ADAPTER));
    expect(true, Packages.features(vm).containsAll(FEATURES));
    expect(12, vm.call(adapter, "getState", "()I"));
    denied(vm, () -> vm.call(adapter, "getName", "()" + STRING));
    profile(vm, adapter);
    classic(vm, adapter);
    mediaRouters(apk);
    expect("02:00:00:00:00:00", vm.call(adapter, "getAddress", "()" + STRING));
    expect(1, vm.call(adapter, "disable", "()Z"));
    expect(10, vm.call(adapter, "getState", "()I"));
    expect("0\n", DeviceSettings.shell(vm, List.of("settings", "get", "global", "bluetooth_on")));
    DeviceSettings.shell(vm, List.of("settings", "put", "global", "bluetooth_on", "1"));
    expect(1, vm.call(adapter, "isEnabled", "()Z"));
    denied(vm, () -> vm.call(adapter, "getScanMode", "()I"));
    Callback cb = new Callback();
    Object scanner = vm.call(adapter, "getBluetoothLeScanner", "()" + BleScanner.SCANNER);
    denied(vm, () -> vm.call(scanner, "startScan", SINGLE, cb.peer));
    permissions.answer(List.of(SCAN, FINE), true);
    expect("ok", ble(vm, "add heart-rate"));
    expect("ok", ble(vm, "add battery"));
    Object fb = vm.construct(BleScanner.FILTER_BUILDER);
    Object uuid = vm.callStatic(Binders.UUID, "fromString", "(" + STRING + ")" + Binders.UUID, "0000180d-0000-1000-8000-00805f9b34fb");
    vm.call(fb, "setServiceUuid", "(" + Binders.UUID + ")" + BleScanner.FILTER_BUILDER, uuid);
    Object filter = vm.call(fb, "build", "()" + BleScanner.FILTER);
    vm.call(scanner, "startScan", FILTERED, List.of(filter), settings(vm, 1, 0), cb.peer);
    expect(0, cb.results.size());
    drain(vm);
    expect(List.of(1), cb.events);
    Object result = cb.results.get(0);
    expect(ADDRESS, vm.call(vm.call(result, "getDevice", "()" + DEVICE), "getAddress", "()" + STRING));
    expect("apksim HR", vm.call(vm.call(result, "getScanRecord", "()" + BleScanner.RECORD), "getDeviceName", "()" + STRING));
    expect("ok", ble(vm, "rssi " + ADDRESS + " -78"));
    expect(now * 1_000_000L, vm.call(result, "getTimestampNanos", "()J"));
    now += 999;
    drain(vm);
    expect(1, cb.results.size());
    now++;
    drain(vm);
    expect(2, cb.results.size());
    expect(now * 1_000_000L, vm.call(cb.results.get(1), "getTimestampNanos", "()J"));
    expect(-58, vm.call(result, "getRssi", "()I"));
    expect(-78, vm.call(cb.results.get(1), "getRssi", "()I"));
    vm.call(scanner, "startScan", SINGLE, cb.peer);
    drain(vm);
    expect(List.of(1, 1, -1), cb.events);
    vm.call(scanner, "stopScan", SINGLE, cb.peer);
    cb.events.clear();
    vm.call(scanner, "startScan", FILTERED, List.of(filter), settings(vm, 6, 0), cb.peer);
    drain(vm);
    now += 1000;
    drain(vm);
    expect("ok", ble(vm, "remove " + ADDRESS));
    drain(vm);
    expect(List.of(2, 4), cb.events);
    vm.call(scanner, "stopScan", SINGLE, cb.peer);
    cb.results.clear();
    vm.call(scanner, "startScan", FILTERED, null, settings(vm, 1, 2000), cb.peer);
    now += 1000;
    drain(vm);
    expect(0, cb.results.size());
    now += 1000;
    drain(vm);
    expect(2, cb.results.size());
    expect("ok (off)", command(vm, "toggle"));
    now += 2000;
    drain(vm);
    expect(2, cb.results.size());
    vm.call(scanner, "startScan", SINGLE, cb.peer);
    drain(vm);
    expect(List.of(2, 4, -3), cb.events);
    command(vm, "on");
    permissions.special(FINE, false);
    vm.call(scanner, "startScan", SINGLE, cb.peer);
    drain(vm);
    expect(2, cb.results.size());
    permissions.special(FINE, true);
    now += 1000;
    drain(vm);
    expect(2, cb.results.size()); // no retroactive access
    vm.call(scanner, "stopScan", SINGLE, cb.peer);
    // A callback scan drains its final batch on stop, even before the first report timer.
    Callback batched = new Callback();
    vm.call(scanner, "startScan", FILTERED, null, settings(vm, 1, 5000), batched.peer);
    vm.call(scanner, "stopScan", SINGLE, batched.peer);
    expect(0, batched.results.size());
    drain(vm);
    expect(1, batched.results.size());
    now += 6000;
    drain(vm);
    expect(1, batched.results.size());
    advertising(vm, adapter, scanner, uuid, filter);
    extended(vm, adapter, scanner, uuid);
    permissions.special(CONNECT, false);
    denied(vm, () -> vm.call(adapter, "getAddress", "()" + STRING));
    BlePeripheralTest.run();
    BleFilterTest.run(apk);
    BleGattTest.run(apk);
    System.out.println("Bluetooth controller, permissions, scripted scans and GATT passed");
  }
}
