package dev.apksim.art;

import dev.apksim.ArtFilter;
import dev.apksim.ArtManifest.Info;
import dev.apksim.ArtManifest.Kind;
import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.IdentityHashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;

/**
 * Broadcasts inside the one app: receivers registered in code and in the manifest, ordered and sticky ones. Nothing
 * reaches another app. System events include the state of a full battery on mains, as BatteryManager and Jobs have it.
 */
final class Broadcasts {
  static final String TYPE = "Landroid/content/BroadcastReceiver;", RESULT = "Landroid/content/BroadcastReceiver$PendingResult;";
  private static final String S = "Ljava/lang/String;", B = "Landroid/os/Bundle;", CONTEXT = "Landroid/content/Context;";

  private record Registration(Obj context, Obj receiver, ArtFilter filter, Object handler, String permission) {}

  /** One delivery. The receiver holds it while onReceive runs, and after goAsync until finish. */
  private static final class Pending {
    int code;
    String data;
    Obj extras;
    final boolean ordered, sticky;
    boolean aborted, async, finished;
    Runnable next;
    CompletableFuture<String> shellResult;
    Pending(boolean ordered, boolean sticky) { this.ordered = ordered; this.sticky = sticky; }
  }

  private record HostReceiver(String action, java.util.function.Consumer<Obj> listener) {}

  private final Vm vm;
  private final List<Registration> receivers = new ArrayList<>();
  private List<HostReceiver> hostReceivers;
  private final Map<String, Obj> sticky = new LinkedHashMap<>();

  AutoCloseable registerHost(String action, java.util.function.Consumer<Obj> listener) {
    HostReceiver entry = new HostReceiver(action, listener);
    synchronized (this) {
      if (hostReceivers == null) hostReceivers = new ArrayList<>();
      hostReceivers.add(entry);
    }
    return () -> {
      synchronized (this) {
        if (hostReceivers != null) hostReceivers.remove(entry);
      }
    };
  }

  private Broadcasts(Vm vm) {
    this.vm = vm;
    hold("android.intent.action.SIM_STATE_CHANGED", Map.of("ss", "ABSENT", "phoneName", "Phone",
        "phone", 0, "slot", 0, "android.telephony.extra.SLOT_INDEX", 0, "android.telephony.extra.SUBSCRIPTION_INDEX", -1));
    // What a phone last said about its sound, its cable and its radios.
    hold("android.media.RINGER_MODE_CHANGED", Map.of("android.media.EXTRA_RINGER_MODE", 2));
    hold("android.media.ACTION_SCO_AUDIO_STATE_UPDATED", Map.of("android.media.extra.SCO_AUDIO_STATE", 0, "android.media.extra.SCO_AUDIO_PREVIOUS_STATE", 0));
    hold("android.hardware.usb.action.USB_STATE", Map.of("connected", false, "configured", false, "host_connected", false));
  }

  private static final String BATTERY = "android.intent.action.BATTERY_CHANGED";

  /** Only a request for battery state should need the platform's drawable table. */
  private synchronized void battery() {
    if (sticky.containsKey(BATTERY)) return;
    Intents battery = new Intents();
    battery.action = BATTERY;
    battery.flags = 0x60000000;
    Map<String, Object> extras = battery.extras().values;
    extras.putAll(Map.of("status", 5, "health", 2, "present", true, "level", 100, "scale", 100, "plugged", 1,
        "voltage", 4300, "temperature", 250, "technology", "Li-ion", "battery_low", false));
    // BatteryService uses the charging icon while full on mains. The emulator reports an unspecified charging state,
    // independent of the battery's STATUS_FULL and whether current is flowing.
    int icon = vm.resources.identifier("stat_sys_battery_charge", "drawable", "android");
    extras.putAll(Map.of("icon-small", icon, "seq", 1, "invalid_charger", 0, "charge_counter", 4_000_000,
        "max_charging_current", 2_000_000, "max_charging_voltage", 5_000_000,
        "android.os.extra.CYCLE_COUNT", 1, "android.os.extra.CHARGING_STATUS", 0, "android.os.extra.CAPACITY_LEVEL", 5));
    sticky.put(battery.action, Intents.peer(battery));
  }

  private void hold(String action, Map<String, Object> extras) {
    Intents i = new Intents();
    i.action = action;
    i.flags = 0x20000000;
    i.extras().values.putAll(extras);
    sticky.put(action, Intents.peer(i));
  }

  private static final String CONNECTIVITY = "android.net.conn.CONNECTIVITY_CHANGE", STATE = "android.net.wifi.STATE_CHANGE";
  private static final String WIFI = "android.net.wifi.WIFI_STATE_CHANGED", SIGNAL = "android.net.wifi.RSSI_CHANGED";

  private synchronized void network() {
    if (!sticky.containsKey(CONNECTIVITY)) networkChanged(null, Connectivity.radios(vm));
  }

  /** Only the system can publish these actions. Guest sendBroadcast still checks every protected action. */
  synchronized void networkChanged(Connectivity.Radios old, Connectivity.Radios next) {
    boolean initial = old == null;
    if (initial || old.wifi() != next.wifi()) {
      int intermediate = next.wifi() ? 2 : 0;
      if (!initial) publish(WIFI, Map.of("wifi_state", intermediate, "previous_wifi_state", old.wifi() ? 3 : 1), true);
      publish(WIFI, Map.of("wifi_state", next.wifi() ? 3 : 1, "previous_wifi_state", intermediate), !initial);
    }
    if (initial || (old.transport() == 1) != (next.transport() == 1))
      publish(STATE, Map.of("networkInfo", info(1, next.transport() == 1)), !initial);
    if (!initial && next.signal() != old.signal() && next.transport() == 1)
      publish(SIGNAL, Map.of("newRssi", next.signal()), true);
    if (!initial && old.airplane() != next.airplane())
      publish("android.intent.action.AIRPLANE_MODE", Map.of("state", next.airplane()), true);
    if (initial || old.transport() != next.transport()) {
      int type = next.online() ? next.transport() : !initial && old.transport() == 0 ? 0 : 1;
      Map<String, Object> extras = new LinkedHashMap<>(Map.of("networkInfo", info(type, next.online()), "networkType", type,
          "inetCondition", next.online() ? 100 : 0));
      if (!next.online()) extras.put("noConnectivity", true);
      publish(CONNECTIVITY, extras, !initial);
    }
  }

  private Object info(int type, boolean connected) {
    return vm.callStatic(Connectivity.MANAGER, "info", "(IZ)Landroid/net/NetworkInfo;", type, connected ? 1 : 0);
  }

  synchronized void ringer(int mode) {
    publish("android.media.RINGER_MODE_CHANGED", Map.of("android.media.EXTRA_RINGER_MODE", mode), true);
  }

  synchronized void volume(int stream, int value, int previous) {
    publish("android.media.VOLUME_CHANGED_ACTION", Map.of(
        "android.media.EXTRA_VOLUME_STREAM_TYPE", stream,
        "android.media.EXTRA_VOLUME_STREAM_VALUE", value,
        "android.media.EXTRA_PREV_VOLUME_STREAM_VALUE", previous), true);
  }

  private void publish(String action, Map<String, Object> extras, boolean changed) {
    hold(action, extras);
    if (!changed) return;
    Obj sent = sticky.get(action);
    for (Registration r : receivers) if (matches(vm, r.filter, Intents.of(sent)))
      Tasks.post(vm, r.handler, () -> deliver(r.context, r.receiver, Intents.copy(sent), new Pending(false, false)));
  }

  /** Unlike the battery and Wi-Fi state, adapter transitions are not sticky. */
  synchronized void bluetooth(String action, Map<String, Object> extras) {
    registered(action, extras);
  }

  /** With MANIFEST also to the receivers of this process that the manifest declares. */
  void bluetooth(String action, Map<String, Object> extras, boolean manifest) {
    registered(action, extras);
    if (!manifest) return;
    Intents event = new Intents();
    event.action = action;
    event.extras().values.putAll(extras);
    Obj sent = Intents.peer(event);
    String process = vm.processes == null ? null : Processes.name(vm);
    for (var found : Packages.resolve(vm, sent, Kind.RECEIVER, 0)) {
      if (process != null && !found.info().process().equals(process)) continue;
      Target target = new Target(vm.framework.app instanceof Obj app ? app : null, null, found.info(), null, 0);
      Tasks.post(vm, null, () -> run(target, Intents.copy(sent), new Pending(false, false)));
    }
  }

  synchronized void registered(String action, Map<String, Object> extras) {
    Intents event = new Intents();
    event.action = action;
    event.flags = 0x40000000; // registered receivers only
    event.extras().values.putAll(extras);
    Obj sent = Intents.peer(event);
    for (Registration r : receivers) if (matches(vm, r.filter, event))
      Tasks.post(vm, r.handler, () -> deliver(r.context, r.receiver, Intents.copy(sent), new Pending(false, false)));
  }

  static Broadcasts of(Vm vm) { return vm.state(Broadcasts.class, Broadcasts::new); }

  private static boolean matches(Vm vm, ArtFilter filter, Intents i) {
    return filter.match(i.action, i.resolveType(vm), i.data == null ? null : i.data.scheme(), Packages.address(i.data), i.categories) >= 0;
  }

  Obj register(Obj context, Obj receiver, Obj filterPeer, String permission, Object handler, int flags) {
    ArtFilter filter = IntentFilters.of(filterPeer);
    if ((flags & 6) == 6) throw new Vm.Thrown(new IllegalArgumentException("Receiver can't specify both RECEIVER_EXPORTED and RECEIVER_NOT_EXPORTED flag"));
    boolean system = !filter.actions.isEmpty() && filter.actions.stream().allMatch(Broadcasts::isProtected);
    if ((flags & 6) == 0 && receiver != null && !system && vm.framework.manifest != null && vm.framework.manifest.targetSdk() >= 34)
      throw new Vm.Thrown(new SecurityException(vm.framework.context.pkg + ": One of RECEIVER_EXPORTED or RECEIVER_NOT_EXPORTED should be "
          + "specified when a receiver isn't being registered exclusively for system broadcasts"));
    List<Obj> held = new ArrayList<>();
    if (filter.actions.contains(BATTERY)) battery();
    if (filter.actions.stream().anyMatch(each -> each.startsWith("android.net."))) network();
    synchronized (this) {
      for (Obj intent : sticky.values()) if (matches(vm, filter, Intents.of(intent))) held.add(intent);
      if (receiver != null) {
        // Several filters of the same receiver use one registration in the activity manager.
        if (receivers.size() >= 1000 && !runnerReceiver(receiver)) {
          Set<Obj> distinct = Collections.newSetFromMap(new IdentityHashMap<>());
          for (Registration r : receivers) if (!runnerReceiver(r.receiver)) distinct.add(r.receiver);
          if (distinct.size() >= 1000 && !distinct.contains(receiver))
            throw new Vm.Thrown(new IllegalStateException("Too many receivers, total of 1000, registered for pid: " + Processes.pid()));
        }
        receivers.add(new Registration(context, receiver, copy(filter), handler, permission));
      }
    }
    if (receiver != null) for (Obj intent : held)
      Tasks.post(vm, handler, () -> deliver(context, receiver, Intents.copy(intent), new Pending(false, true)));
    return held.isEmpty() ? null : Intents.arrived(vm, Intents.copy(held.get(0)), receiver == null ? vm.loaders.app() : vm.loaders.defining(receiver.type));
  }

  private ArtFilter copy(ArtFilter filter) {
    Obj from = new Obj(IntentFilters.TYPE), to = new Obj(IntentFilters.TYPE);
    from.data = filter;
    IntentFilters.call(vm, IntentFilters.TYPE, "<init>(" + IntentFilters.TYPE + ")V", to, new Object[]{from});
    return (ArtFilter) to.data;
  }

  // ActivityScenario uses transient receivers to drive its helper activities, even to close a
  // scenario. Keep this test-runner traffic outside the app's quota so teardown remains possible.
  private boolean runnerReceiver(Obj receiver) {
    return vm.instrumentation != null && receiver.type.startsWith("Landroidx/test/core/app/InstrumentationActivityInvoker$");
  }

  // Follow ContextWrappers, not fields captured by the receiver. An Application registration outlives the screen.
  synchronized void destroyed(Obj owner) {
    if (receivers.isEmpty()) return;
    Object base = owner.data instanceof Screen s ? s.base : owner.data;
    Set<Obj> seen = Collections.newSetFromMap(new IdentityHashMap<>());
    receivers.removeIf(r -> {
      seen.clear();
      for (Obj at = r.context; at != null && seen.add(at); at = at.data instanceof Obj next ? next : null)
        if (at == owner || at == base) return true;
      return false;
    });
  }

  synchronized void unregister(Obj receiver) {
    if (receiver == null || !receivers.removeIf(r -> r.receiver == receiver))
      throw new Vm.Thrown(new IllegalArgumentException("Receiver not registered: " + receiver));
  }

  /** Broadcasts only the system may send. An app that tries gets a SecurityException on a phone. */
  private static final class Protected {
    static final java.util.Set<String> ALL = read();
    private static java.util.Set<String> read() {
      try (var in = Broadcasts.class.getResourceAsStream("protected.txt")) {
        return java.util.Set.of(new String(in.readAllBytes(), java.nio.charset.StandardCharsets.UTF_8).lines().filter(l -> !l.startsWith("#")).toArray(String[]::new));
      } catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
    }
  }
  private static boolean isProtected(String action) { return Protected.ALL.contains(action); }

  // Check before modifying the stored copy too. A rejected send must leave the system's sticky state intact.
  private static String checkedAction(String action) {
    if (action != null && isProtected(action))
      throw new Vm.Thrown(new SecurityException("Permission Denial: not allowed to send broadcast " + action + " from uid=10000"));
    return action;
  }

  private record Target(Obj context, Obj receiver, Info declared, Object handler, int priority) {}

  private void deliver(Obj context, Obj receiver, Obj intent, Pending pending) {
    if (!(receiver.data instanceof Dynamic.Target)) receiver.data = pending;
    Intents.arrived(vm, intent, vm.loaders.defining(receiver.type));
    if (vm.framework.guestPlugins != null && pending.extras != null) pending.extras = Extras.arrived(pending.extras, vm.loaders.defining(receiver.type));
    try { vm.call(receiver, "onReceive", "(" + CONTEXT + Intents.TYPE + ")V", context, intent); }
    finally { if (!pending.async) finish(pending); }
  }

  private void finish(Pending pending) {
    synchronized (pending) {
      if (pending.finished) throw new Vm.Thrown(new IllegalStateException("Broadcast already finished"));
      pending.finished = true;
    }
    if (pending.next != null) pending.next.run();
  }

  /** Resolve a real manifest receiver. The guest library decides how to forward the message. */
  String push(String text) {
    Intents i = new Intents();
    i.action = "com.google.android.c2dm.intent.RECEIVE";
    i.packageName = vm.framework.context.pkg;
    i.extras = new Extras();
    try {
      i.extras.values.putAll(dev.apksim.net.PushPayload.parse(text));
    } catch (IllegalArgumentException | IndexOutOfBoundsException e) {
      return "error: " + e.getMessage();
    }
    i.extras.values.put("google.message_id", "apksim-" + System.nanoTime());
    i.extras.values.put("google.sent_time", System.currentTimeMillis());
    i.extras.values.put("from", "apksim");
    Obj peer = Intents.peer(i);
    var targets = Packages.resolve(vm, peer, Kind.RECEIVER, 0);
    if (targets.isEmpty()) return "error: the app has no FCM receiver (" + i.action + ")";
    i.component = new Component(i.packageName, targets.get(0).info().name());
    send(peer, null, false, null, null, null);
    return "pushed through " + i.component.name();
  }

  /** A PendingIntent can supply an initial result code even for an unordered callback. */
  void pendingIntent(Obj sent, int code) {
    Pending result = new Pending(false, false);
    result.code = code;
    send(sent, null, false, result, null, null);
  }

  /** Every receiver gets its own copy. An ordered broadcast waits for each before the next, highest priority first. */
  void send(Obj sent, String permission, boolean ordered, Pending result, Obj last, Object scheduler) {
    Obj peer = Intents.copy(sent);
    Intents intent = Intents.of(peer);
    checkedAction(intent.action);
    if (permission != null && vm.framework.context.permission(permission) != 0) return;
    List<HostReceiver> matchedHost = null;
    synchronized (this) {
      if (hostReceivers != null) {
        for (HostReceiver hr : hostReceivers) {
          if (hr.action.equals(intent.action)) {
            if (matchedHost == null) matchedHost = new ArrayList<>(1);
            matchedHost.add(hr);
          }
        }
      }
    }
    if (matchedHost != null) {
      for (HostReceiver hr : matchedHost) {
        Obj copy = Intents.copy(peer);
        vm.framework.loopers.postMain(() -> hr.listener.accept(copy));
      }
    }
    List<Target> targets = new ArrayList<>();
    String pkg = vm.framework.context.pkg;
    if (intent.component == null && (intent.packageName == null || intent.packageName.equals(pkg))) {
      Set<Object> seen = Collections.newSetFromMap(new IdentityHashMap<>());
      synchronized (this) {
        for (Registration r : receivers) {
          if (r.permission != null && vm.framework.context.permission(r.permission) != 0) continue;
          if (matches(vm, r.filter, intent) && (r.receiver == null || seen.add(r.receiver)))
            targets.add(new Target(r.context, r.receiver, null, r.handler, r.filter.priority));
        }
      }
    }
    // Since API 26 the manifest's receivers only hear broadcasts that name the app.
    String currentProcess = vm.processes != null ? Processes.name(vm) : null;
    if (intent.component != null || intent.packageName != null || vm.framework.manifest != null && vm.framework.manifest.targetSdk() < 26)
      for (var found : Packages.resolve(vm, peer, Kind.RECEIVER, 0)) {
        if (currentProcess != null && !found.info().process().equals(currentProcess)) continue;
        targets.add(new Target(vm.framework.app instanceof Obj app ? app : null, null, found.info(), null, found.filter() == null ? 0 : found.filter().priority));
      }
    if (ordered) targets.sort(Comparator.comparingInt(t -> -t.priority));
    if (ordered) {
      if (last != null) targets.add(new Target(vm.framework.app instanceof Obj app ? app : null, last, null, scheduler, 0));
      chain(targets, 0, peer, result);
    } else for (Target t : targets) {
      Pending pending = new Pending(false, false);
      if (result != null) pending.code = result.code;
      Tasks.post(vm, t.handler, () -> run(t, Intents.copy(peer), pending));
    }
    if (vm.processes != null) vm.processes.broadcast(peer, permission, false);
    if (vm.framework.peers != null && permission == null && !ordered) vm.framework.peers.broadcast(peer);
  }

  /** Only the exported, unguarded manifest receiver selected again by the receiving app. */
  void receivePeer(Obj intent, Info info) {
    checkedAction(Intents.of(intent).action);
    Target t = new Target(vm.framework.app instanceof Obj app ? app : null, null, info, null, 0);
    Tasks.post(vm, null, () -> run(t, intent, new Pending(false, false)));
  }

  /** Delivers a broadcast originating from another process or shell/peer to this process's receivers. */
  void receiveRemote(Obj sent, String permission, boolean shell, int senderUid, String senderPkg, boolean manifestOnly) {
    if (permission != null && vm.framework.context.permission(permission) != 0) return;
    Obj peer = Intents.copy(sent);
    Intents intent = Intents.of(peer);
    List<Target> targets = new ArrayList<>();
    String pkg = vm.framework.context.pkg;
    if (!manifestOnly && intent.component == null && (intent.packageName == null || intent.packageName.equals(pkg))) {
      Set<Object> seen = Collections.newSetFromMap(new IdentityHashMap<>());
      synchronized (this) {
        for (Registration r : receivers) {
          if (r.permission != null && vm.framework.context.permission(r.permission) != 0) continue;
          if (matches(vm, r.filter, intent) && (r.receiver == null || seen.add(r.receiver)))
            targets.add(new Target(r.context, r.receiver, null, r.handler, r.filter.priority));
        }
      }
    }
    String currentProcess = Processes.name(vm);
    boolean explicit = intent.component != null || intent.packageName != null;
    if (explicit || shell || vm.framework.targetSdk() < 26) {
      for (var found : Packages.resolve(vm, peer, Kind.RECEIVER, 0)) {
        if (!found.info().process().equals(currentProcess)) continue;
        String reqPerm = found.info().attribute("permission");
        if (reqPerm != null && !manifestOnly && vm.framework.context.permission(reqPerm) != 0) continue;
        targets.add(new Target(vm.framework.app instanceof Obj app ? app : null, null, found.info(), null, found.filter() == null ? 0 : found.filter().priority));
      }
    }
    for (Target t : targets) Tasks.post(vm, t.handler, () -> run(t, Intents.copy(peer), new Pending(false, false)));
  }

  /** Sends a launch {@code --broadcast ACTION[;es|ez|ei|el|ef:KEY=VALUE]...} across all processes as shell. */
  static void sendShell(Vm vm, String spec) {
    String[] parts = spec.split(";");
    Intents intent = new Intents();
    intent.action = parts[0];
    for (int i = 1; i < parts.length; i++) {
      int colon = parts[i].indexOf(':');
      int eq = parts[i].indexOf('=', colon + 1);
      if (colon < 0 || eq < 0) continue;
      String kind = parts[i].substring(0, colon);
      String key = parts[i].substring(colon + 1, eq);
      String val = parts[i].substring(eq + 1);
      switch (kind) {
        case "es" -> intent.extras().values.put(key, val);
        case "ez" -> intent.extras().values.put(key, Boolean.valueOf(val));
        case "ei" -> intent.extras().values.put(key, Integer.valueOf(val));
        case "el" -> intent.extras().values.put(key, Long.valueOf(val));
        case "ef" -> intent.extras().values.put(key, Float.valueOf(val));
      }
    }
    Obj peer = Intents.peer(intent);
    Broadcasts all = of(vm);
    all.receiveRemote(peer, null, true, Processes.uid(vm), vm.framework.context.pkg, false);
    if (vm.processes != null) vm.processes.broadcast(peer, null, true);
  }

  private void run(Target target, Obj intent, Pending pending) {
    if (target.declared == null) {
      synchronized (this) {
        if (!pending.ordered && receivers.stream().noneMatch(r -> r.receiver == target.receiver)) return; // unregistered since
      }
      deliver(target.context, target.receiver, intent, pending);
      return;
    }
    Intents.of(intent).component = new Component(vm.framework.context.pkg, target.declared.name());
    deliver(target.context, Factory.make(vm, Kind.RECEIVER, target.declared.name(), intent), intent, pending);
  }

  /** am broadcast uses the ordered result of the final receiver, including goAsync and abortBroadcast. */
  void shell(Obj intent, CompletableFuture<String> result) {
    Pending start = new Pending(true, false);
    start.shellResult = result;
    send(intent, null, true, start, null, null);
  }

  private void chain(List<Target> targets, int index, Obj intent, Pending before) {
    if (before.shellResult != null && (before.aborted || index >= targets.size())) {
      Extras extras = before.extras == null ? null : Extras.of(before.extras);
      before.shellResult.complete("result=" + before.code + (before.data == null ? "" : ", data=\"" + before.data + "\"")
          + (extras == null || extras.values.isEmpty() ? "" : ", extras: " + extras));
      return;
    }
    boolean stopped = before.aborted && index < targets.size();
    int at = stopped ? targets.size() - 1 : index;
    if (at >= targets.size() || stopped && at < index) return;
    Target target = targets.get(at);
    Pending pending = new Pending(true, false);
    pending.shellResult = before.shellResult;
    pending.code = before.code;
    pending.data = before.data;
    pending.extras = before.extras;
    pending.next = () -> chain(targets, at + 1, intent, pending);
    Tasks.post(vm, target.handler, () -> run(target, Intents.copy(intent), pending));
  }

  private synchronized void keep(Obj intent) {
    Obj copy = Intents.copy(intent);
    sticky.put(checkedAction(Intents.of(copy).action), copy);
  }

  /** The Context methods of this subject. */
  static Object context(Vm vm, String method, Obj self, Object[] a) {
    int open = method.indexOf('(');
    String name = method.substring(0, open);
    Broadcasts all = of(vm);
    switch (name) {
      case "registerReceiver" -> {
        if (a.length < 4) return all.register(self, (Obj) a[0], (Obj) a[1], null, null, a.length == 3 ? (int) a[2] : 0);
        return all.register(self, (Obj) a[0], (Obj) a[1], (String) a[2], a[3], a.length == 5 ? (int) a[4] : 0);
      }
      case "unregisterReceiver" -> all.unregister((Obj) a[0]);
      case "sendBroadcast", "sendBroadcastAsUser" -> {
        all.send((Obj) a[0], a.length > 1 && a[a.length > 2 ? 1 : a.length - 1] instanceof String p ? p : null, false, null, null, null);
        if (vm.instrumentation != null && method.equals("sendBroadcast(Landroid/content/Intent;)V"))
          vm.instrumentation.scenarioBroadcast(vm, Intents.of((Obj) a[0]));
      }
      case "sendBroadcastWithMultiplePermissions" -> {
        for (String permission : (String[]) a[1]) if (vm.framework.context.permission(permission) != 0) return null;
        all.send((Obj) a[0], null, false, null, null, null);
      }
      case "sendOrderedBroadcast" -> {
        Pending start = new Pending(true, false);
        Obj last = null;
        Object handler = null;
        int at = a.length - 5; // ..., resultReceiver, scheduler, initialCode, initialData, initialExtras
        if (a.length >= 7 && method.contains(TYPE)) {
          last = (Obj) a[at];
          handler = a[at + 1];
          start.code = (int) a[at + 2];
          start.data = (String) a[at + 3];
          start.extras = (Obj) a[at + 4];
        } else if (a.length > 3) return Platform.MISSING;
        all.send((Obj) a[0], (String) a[1], true, start, last, handler);
      }
      case "sendStickyBroadcast" -> { all.keep((Obj) a[0]); all.send((Obj) a[0], null, false, null, null, null); }
      case "removeStickyBroadcast" -> { synchronized (all) { all.sticky.remove(checkedAction(Intents.of(a[0]).action)); } }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (method.equals("<init>()V")) return null;
    if (self == null) return Platform.MISSING;
    Pending pending = self.data instanceof Pending p ? p : null;
    boolean result = owner.equals(RESULT);
    switch (method) {
      case "goAsync()" + RESULT -> {
        if (pending == null || pending.finished) return null;
        pending.async = true;
        Obj out = new Obj(RESULT);
        out.data = pending;
        self.data = null;
        return out;
      }
      case "finish()V" -> { if (result) { of(vm).finish(pending); return null; } }
      case "isOrderedBroadcast()Z" -> { return pending != null && pending.ordered ? 1 : 0; }
      case "isInitialStickyBroadcast()Z" -> { return pending != null && pending.sticky ? 1 : 0; }
      case "peekService(" + CONTEXT + Intents.TYPE + ")Landroid/os/IBinder;" -> { return Services.peek(vm, (Obj) a[1]); }
      case "getSentFromUid()I" -> { return -1; }
      case "getSentFromPackage()" + S -> { return null; }
      case "setOrderedHint(Z)V", "setDebugUnregister(Z)V" -> { return null; } // documented as debugging hints only
      case "getDebugUnregister()Z" -> { return 0; }
      case "getResultCode()I" -> { return pending == null ? 0 : pending.code; }
      case "getResultData()" + S -> { return pending == null ? null : pending.data; }
      case "getAbortBroadcast()Z" -> { return pending != null && pending.aborted ? 1 : 0; }
      case "getResultExtras(Z)" + B -> {
        if (pending == null) return null;
        if (pending.extras == null && (int) a[0] != 0) pending.extras = Extras.peer(new Extras());
        return pending.extras;
      }
    }
    if (pending == null) return switch (method) {
      case "setResultCode(I)V", "setResultData(" + S + ")V", "setResultExtras(" + B + ")V", "setResult(I" + S + B + ")V", "abortBroadcast()V" ->
          throw new Vm.Thrown(new IllegalStateException("Call while result is not pending"));
      default -> Platform.MISSING;
    };
    switch (method) {
      case "setResultCode(I)V" -> pending.code = (int) a[0];
      case "setResultData(" + S + ")V" -> pending.data = (String) a[0];
      case "setResultExtras(" + B + ")V" -> pending.extras = (Obj) a[0];
      case "setResult(I" + S + B + ")V" -> { pending.code = (int) a[0]; pending.data = (String) a[1]; pending.extras = (Obj) a[2]; }
      case "abortBroadcast()V" -> pending.aborted = true;
      case "clearAbortBroadcast()V" -> pending.aborted = false;
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
