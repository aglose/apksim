package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import dev.apksim.net.TrafficProfile;
import java.io.IOException;
import java.net.HttpURLConnection;
import java.net.Socket;
import java.util.WeakHashMap;

/** The guest's simulated radios and the separate launch policy for network access. */
final class Connectivity {
  static final String MANAGER = "Landroid/net/ConnectivityManager;", NETWORK = "Landroid/net/Network;", WIFI = "Landroid/net/wifi/WifiManager;";
  static final String AWARE = "Landroid/net/wifi/aware/WifiAwareManager;", RTT = "Landroid/net/wifi/rtt/WifiRttManager;";
  private static final int[] LEVELS = {-95, -82, -71, -60, -50};

  // A feature override can expose the manager. It cannot turn an ordinary Wi-Fi connection
  // into an Aware cluster or a ranging radio. Check permissions even on a cached manager.
  static Object optionalWifi(Vm vm, String owner, String method, Object[] a) {
    if (owner.equals(RTT)) {
      if (method.equals("isAvailable()Z")) return 0;
      if (!method.equals("getRttCharacteristics()" + Extras.BUNDLE)) return Platform.MISSING;
      requireWifiState(vm);
      return vm.construct(Extras.BUNDLE);
    }
    return switch (method) {
      case "isAvailable()Z", "isDeviceAttached()Z", "isInstantCommunicationModeEnabled()Z",
           "isSetChannelOnDataPathSupported()Z" -> { requireWifiState(vm); yield 0; }
      case "getAvailableAwareResources()Landroid/net/wifi/aware/AwareResources;",
           "getCharacteristics()Landroid/net/wifi/aware/Characteristics;" -> { requireWifiState(vm); yield null; }
      case "getPairedDevices(Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V",
           "isOpportunisticModeEnabled(Ljava/util/concurrent/Executor;Ljava/util/function/Consumer;)V" -> {
        requireWifiState(vm);
        if (a[0] == null || a[1] == null) throw new Vm.Thrown(new NullPointerException("executor and callback required"));
        Object value = method.startsWith("getPairedDevices") ? new java.util.ArrayList<>() : Boolean.FALSE;
        Tasks.execute(vm, a[0], () -> vm.call(a[1], "accept", "(Ljava/lang/Object;)V", value));
        yield null;
      }
      default -> Platform.MISSING;
    };
  }

  private static void requireWifiState(Vm vm) {
    if (vm.framework.context.permission("android.permission.ACCESS_WIFI_STATE") != 0)
      throw new Vm.Thrown(new SecurityException("requires android.permission.ACCESS_WIFI_STATE"));
  }

  record Radios(boolean wifi, boolean mobile, boolean airplane, int signal) {
    Radios(boolean airplane) { this(true, false, airplane, -50); }
    boolean wifiConnected() { return wifi && !airplane; }
    boolean mobileConnected() { return mobile && !airplane; }
    boolean online() { return wifiConnected() || mobileConnected(); }
    int transport() { return wifiConnected() ? 1 : mobileConnected() ? 0 : -1; }

    // Internal to adb instrumentation. A traffic profile alone cannot distinguish Wi-Fi from cellular.
    String snapshot() { return wifi + "," + mobile + "," + airplane + "," + signal; }

    static Radios restore(String snapshot) {
      if (!snapshot.matches("(true|false),(true|false),(true|false),-?[0-9]{1,3}"))
        throw new IllegalArgumentException("invalid radio snapshot");
      String[] fields = snapshot.split(",");
      int signal = Integer.parseInt(fields[3]);
      if (signal < -127 || signal > 0) throw new IllegalArgumentException("invalid RSSI");
      return new Radios(Boolean.parseBoolean(fields[0]), Boolean.parseBoolean(fields[1]),
          Boolean.parseBoolean(fields[2]), signal);
    }

    String status() {
      int level = signal < -88 ? 0 : signal < -77 ? 1 : signal < -66 ? 2 : signal < -55 ? 3 : 4;
      return (online() ? "online" : "offline") + "; wifi " + (wifi ? "on" : "off")
          + (transport() == 1 ? ", connected, " + signal + " dBm (level " + level + " of 4)" : "")
          + "; mobile data " + (mobile ? "on" : "off");
    }
  }

  // Do not keep a guest's abandoned connections alive. Register a socket before connect so that a radio
  // change while connect blocks also closes it. Internal loopback sockets stay entirely inside the guest.
  private final WeakHashMap<Object, Boolean> connections = new WeakHashMap<>();

  private final WeakHashMap<HttpURLConnection, Traffic> requests = new WeakHashMap<>();

  static Traffic traffic(Vm vm, HttpURLConnection http) {
    Connectivity state = state(vm);
    if (state.selected == TrafficProfile.ONLINE) return null;
    synchronized (state.requests) { return state.requests.computeIfAbsent(http, ignored -> new Traffic(vm)); }
  }

  static boolean track(Vm vm, Object connection) {
    Connectivity state = vm.state(Connectivity.class, Connectivity::new);
    synchronized (state.connections) {
      if (!online(vm)) return false;
      state.connections.put(connection, true);
      return true;
    }
  }

  private void change(Vm vm, Radios next, boolean reconnect) {
    Object[] previous;
    synchronized (connections) {
      boolean close = reconnect || current.transport() != next.transport();
      current = next;
      vm.network = vm.replay == null && vm.networkAllowed && next.online();
      if (!close || connections.isEmpty()) return;
      previous = connections.keySet().toArray();
      connections.clear();
    }
    for (Object connection : previous) {
      try {
        if (connection instanceof Socket socket) socket.close();
        else if (connection instanceof HttpURLConnection http) http.disconnect();
      } catch (IOException ignored) { }
    }
  }

  /** Set before app code runs, including discovery of instrumentation tests. --no-network blocks
   * traffic independently of the profile that Android reports to the app. */
  record Profile(TrafficProfile shape, boolean blocked, Radios initial) {
    Profile(TrafficProfile shape, boolean blocked) { this(shape, blocked, new Radios(shape == TrafficProfile.OFFLINE)); }
    static final Profile ONLINE = new Profile(TrafficProfile.ONLINE, false);
    static final Profile OFFLINE = new Profile(TrafficProfile.OFFLINE, false);
    static final Profile BLOCKED = OFFLINE.blockedLaunch();

    static Profile parse(String name) { return new Profile(TrafficProfile.parse(name), false); }

    Profile blockedLaunch() { return new Profile(shape, true, initial); }

    Profile blockedLaunch(String snapshot) {
      if (snapshot == null) return blockedLaunch();
      Radios radios = Radios.restore(snapshot);
      if (radios.online() != initial.online()) throw new IllegalArgumentException("radio snapshot disagrees with profile");
      return new Profile(shape, true, radios);
    }

    static int parseSignal(String spec) {
      if (spec == null || spec.isEmpty()) throw new IllegalArgumentException("--wifi-signal takes dBm (-126..-1) or level:N (0-4)");
      if (spec.startsWith("level:")) {
        try {
          int level = Integer.parseInt(spec.substring(6));
          if (level < 0 || level >= LEVELS.length) throw new IllegalArgumentException("--wifi-signal level takes 0-4");
          return LEVELS[level];
        } catch (NumberFormatException e) {
          throw new IllegalArgumentException("--wifi-signal level takes 0-4");
        }
      }
      try {
        int dbm = Integer.parseInt(spec);
        if (dbm < -126 || dbm > -1) throw new IllegalArgumentException("--wifi-signal takes dBm (-126..-1) or level:N (0-4)");
        return dbm;
      } catch (NumberFormatException e) {
        throw new IllegalArgumentException("--wifi-signal takes dBm (-126..-1) or level:N (0-4)");
      }
    }

    Profile withRadios(boolean wifi, boolean mobile, int signal) {
      return new Profile(shape, blocked, new Radios(wifi, mobile, shape == TrafficProfile.OFFLINE, signal));
    }

    void initialize(Vm vm) {
      vm.networkAllowed = !blocked;
      state(vm).current = initial;
      vm.network = !blocked && initial.online();
      if (shape != TrafficProfile.OFFLINE && shape != TrafficProfile.ONLINE) state(vm).selected = shape;
    }
  }

  // Keep the previous conditions in airplane mode. Only an explicit "network online" clears them.
  private volatile TrafficProfile selected = TrafficProfile.ONLINE;
  private static Connectivity state(Vm vm) { return vm.state(Connectivity.class, Connectivity::new); }
  static TrafficProfile profile(Vm vm) { return state(vm).selected; }

  static int bandwidth(Vm vm, boolean down, int maximum) {
    int rate = profile(vm).rate(down);
    return rate == 0 ? maximum : Math.min(rate, maximum);
  }

  private String status(Vm vm) {
    String result = current.status();
    if (!vm.networkAllowed) result += "; --no-network blocks traffic";
    if (current.online() && selected != TrafficProfile.ONLINE) result += "; " + selected.describe();
    result += vm.net.statusSuffix();
    return vm.replay == null ? result : result + "; " + vm.replay.status();
  }

  private volatile Radios current;
  private Connectivity(Vm vm) { current = new Radios(!vm.network); }

  static Radios radios(Vm vm) { return vm.state(Connectivity.class, Connectivity::new).current; }
  /** Whether traffic may flow, including via replay. Framework queries use radios(vm) instead. */
  static boolean online(Vm vm) { return vm.networkAllowed && (vm.replay == null ? vm.network : radios(vm).online()); }
  static Obj active(Vm vm) { return (Obj) vm.callStatic(MANAGER, "active", "()" + NETWORK); }

  static void reconnect(Vm vm) {
    var state = state(vm);
    state.change(vm, state.current, true);
  }

  static boolean setWifiFromApp(Vm vm, boolean on) {
    if (on && !vm.networkAllowed) return false;
    Tasks.post(vm, null, () -> command(vm, on ? "wifi on" : "wifi off"));
    return true;
  }

  static String command(Vm vm, String args) {
    var state = vm.state(Connectivity.class, Connectivity::new);
    Radios old = state.current;
    String trimmed = args.trim();
    if (trimmed.equals("unmatched") || trimmed.equals("unmatched clear"))
      return vm.replay == null ? "error: no replay" : vm.replay.unmatched(trimmed.endsWith(" clear"));
    if (trimmed.equals("failures") || trimmed.equals("failures clear"))
      return vm.net.failuresCommand(trimmed.endsWith(" clear"));
    if (trimmed.equals("save"))
      return vm.net.saveCommand();
    TrafficProfile before = state.selected, profile = before;
    String[] words = trimmed.split("\\s+");
    if (words[0].equals("rule")) return vm.net.inspector.ruleCommand(vm, words);
    if (words[0].equals("exchanges")) return vm.net.inspector.exchangesCommand(words);
    if (words[0].equals("detail")) return vm.net.inspector.detailCommand(words);
    boolean wifi = old.wifi, mobile = old.mobile, airplane = old.airplane;
    int signal = old.signal;
    String usage = "error: usage: network [online|offline|airplane-off|3g|lossy|latency MS|bandwidth KBPS|reconnect|unmatched [clear]|failures [clear]|save|rule ...|detail ID|wifi [on|off|toggle|signal DBM|signal level N]|cellular [on|off|toggle]]";
    switch (words[0]) {
      case "", "status" -> { return words.length == 1 ? state.status(vm) : usage; }
      case "reconnect" -> {
        if (words.length != 1) return usage;
        state.change(vm, old, true);
        return state.status(vm);
      }
      case "online", "offline", "airplane-off" -> {
        if (words.length != 1) return usage;
        airplane = words[0].equals("offline");
        if (words[0].equals("online")) profile = TrafficProfile.ONLINE;
        if (!airplane && !vm.networkAllowed) return "error: --no-network prevents going online";
      }
      case "wifi", "cellular", "mobile", "data" -> {
        boolean isWifi = words[0].equals("wifi");
        if (words.length == 1) return old.status();
        if (isWifi && words[1].equals("signal")) {
          try {
            if (words.length == 3) signal = Integer.parseInt(words[2]);
            else if (words.length == 4 && words[2].equals("level")) signal = LEVELS[Integer.parseInt(words[3])];
            else return usage;
          } catch (NumberFormatException | ArrayIndexOutOfBoundsException e) { return usage; }
          if (signal < -127 || signal > 0) return "error: expected RSSI -127 to 0 dBm";
        } else {
          if (words.length != 2 || !(words[1].equals("on") || words[1].equals("off") || words[1].equals("toggle"))) return usage;
          boolean on = words[1].equals("on") || words[1].equals("toggle") && !(isWifi ? wifi : mobile);
          if (on && !vm.networkAllowed) return "error: --no-network prevents enabling a radio";
          if (isWifi) wifi = on;
          else mobile = on;
        }
      }
      default -> {
        try { profile = TrafficProfile.parse(args); }
        catch (IllegalArgumentException bad) { return usage; }
        if (!vm.networkAllowed) return "error: --no-network prevents enabling a profile";
        airplane = profile == TrafficProfile.OFFLINE;
        if (airplane) profile = before;
      }
    }
    Radios next = new Radios(wifi, mobile, airplane, signal);
    if (next.equals(old) && profile == before) return state.status(vm);
    state.selected = profile;
    boolean rates = profile.rate(true) != before.rate(true) || profile.rate(false) != before.rate(false);
    state.change(vm, next, before == TrafficProfile.ONLINE && profile != TrafficProfile.ONLINE);
    DeviceSettings.radiosChanged(vm, old, next);
    if (next.equals(old) && !rates) return state.status(vm);
    Object manager = vm.framework.context.instance(MANAGER);
    vm.call(manager, "radiosChanged", "(ZZZ)V", old.signal != signal ? 1 : 0, !old.online() && next.online() ? 1 : 0, rates ? 1 : 0);
    if (!next.equals(old)) {
      Broadcasts.of(vm).networkChanged(old, next);
      Jobs.of(vm).networkChanged();
    }
    return state.status(vm);
  }

  static void permitted(Vm vm) {
    var manifest = vm.framework.manifest;
    if (manifest != null && !manifest.requests("android.permission.ACCESS_NETWORK_STATE"))
      throw new Vm.Thrown(new SecurityException("ConnectivityService: Neither user " + Processes.UID
          + " nor current process has android.permission.ACCESS_NETWORK_STATE."));
  }
}
