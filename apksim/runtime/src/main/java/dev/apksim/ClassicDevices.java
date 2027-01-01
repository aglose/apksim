package dev.apksim;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/**
 * Classic Bluetooth devices, headphones or a headset with a serial channel (docs/bluetooth.md): paired, connecting and
 * disconnecting as the `bluetooth connect|disconnect` commands say, and in which order the Bluetooth stack and the audio
 * service tell apps of it. A connection is ACL_CONNECTED, then for each profile (A2DP, HFP) its CONNECTION_STATE_CHANGED steps
 * and the adapter's; a lost one is ACTION_AUDIO_BECOMING_NOISY first, which media apps pause on, then the steps back
 * and ACL_DISCONNECTED. How an app is told is the engine's ({@link Stack}). Their serial sockets are {@link #sockets}.
 * Both engines use it, so it needs only the JDK.
 *
 * <p>State is guarded by this object; the engine is called without the lock. Commands come one at a time.
 */
public final class ClassicDevices {
  /** BluetoothProfile's. */
  public static final int HFP = 1, A2DP = 2;
  /** Connection states, the same numbers for a profile and the adapter. */
  public static final int DISCONNECTED = 0, CONNECTING = 1, CONNECTED = 2, DISCONNECTING = 3;
  /** BluetoothDevice's bond states. */
  public static final int BOND_NONE = 10, BONDING = 11, BONDED = 12;
  /** The serial port service, which createRfcommSocket(channel) is taken to mean. */
  public static final UUID SERIAL_PORT = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb");

  /** Audio/video, headphones, with the audio and rendering service bits, as headphones say of themselves. */
  private static final int HEADPHONES = 0x240418;
  private static final int UNCATEGORIZED = 0x1f00;
  private static final String OPTIONS = "[profiles=a2dp,hfp|none] [uuids=UUID,...] [class=HEX]";
  private static final String USAGE = "usage: bluetooth connect ADDR " + OPTIONS + " [battery=N] [name=NAME] | pair ADDR " + OPTIONS
      + " [name=NAME] | disconnect ADDR | forget ADDR | battery ADDR N | devices | rfcomm [send ADDR[#SOCKET] HEX | close ADDR[#SOCKET]]";

  /** What an engine makes of it: broadcasts, the audio service's outputs. */
  public interface Stack {
    boolean on();

    /** ACTION_BOND_STATE_CHANGED. */
    void bond(Remote r, int from, int to);

    /** What it says of itself (name, class, services), or that it is connected, is another now. */
    default void changed(Remote r) {}

    /** ACL_CONNECTED, ACL_DISCONNECTED. */
    void link(Remote r, boolean up);

    void adapter(Remote r, int from, int to);

    void profile(Remote r, int profile, int from, int to);

    void battery(Remote r);

    /** ACTION_AUDIO_BECOMING_NOISY: media no longer plays on headphones. */
    void noisy();

    /** An output for media (A2DP) or calls (HFP) came or went. */
    void output(Output o, boolean added);

    /** Media plays somewhere else now. */
    default void routed() {}
  }

  /** An audio output that a connected device is. */
  public record Output(int id, int profile, String name, String address) {}

  public static final class Remote {
    public final String address;
    private volatile String name;
    private volatile int battery = -1;
    private volatile int deviceClass;
    private volatile boolean connected;
    private final Set<UUID> uuids = new LinkedHashSet<>();
    /** What it connects with when it is not told. */
    private Set<Integer> supported = Set.of();
    /** Those connected now, each an output. */
    private final Map<Integer, Output> profiles = new LinkedHashMap<>();

    private Remote(String address) {
      this.address = address;
    }

    public String name() {
      return name;
    }

    /** -1: not known. */
    public int battery() {
      return battery;
    }

    public int deviceClass() {
      return deviceClass;
    }

    public boolean connected() {
      return connected;
    }
  }

  private final Stack stack;
  private final Map<String, Remote> remotes = new LinkedHashMap<>();
  private int nextOutput = 100;  // the built-in ports have the numbers below
  public final RfcommSockets sockets = new RfcommSockets(this);

  public ClassicDevices(Stack stack) {
    this.stack = stack;
  }

  /** Nothing is paired, and nobody is told. */
  public void clear() {
    synchronized (this) {
      remotes.clear();
    }
    sockets.reset();
  }

  // ---------------------------------------------------------------- what the engines ask

  public synchronized Remote remote(String address) {
    return remotes.get(address);
  }

  /** The paired devices. */
  public synchronized List<Remote> all() {
    return new ArrayList<>(remotes.values());
  }

  public synchronized List<UUID> uuids(Remote r) {
    return new ArrayList<>(r.uuids);
  }

  /** Those connected with PROFILE. */
  public synchronized List<Remote> connected(int profile) {
    List<Remote> l = new ArrayList<>();
    for (Remote r : remotes.values()) if (r.profiles.containsKey(profile)) l.add(r);
    return l;
  }

  public synchronized boolean connected(String address, int profile) {
    Remote r = remotes.get(address);
    return r != null && r.profiles.containsKey(profile);
  }

  /** Whether the device is connected and has the serial service. */
  synchronized boolean offers(String address, UUID service) {
    Remote r = remotes.get(address);
    return r != null && r.connected && r.uuids.contains(service);
  }

  /** The headphones that media plays on, those that connected last; or null. */
  public synchronized Output media() {
    Output last = null;
    for (Remote r : remotes.values()) {
      Output o = r.profiles.get(A2DP);
      if (o != null && (last == null || o.id > last.id)) last = o;
    }
    return last;
  }

  /** The outputs there are for calls, and with MEDIA those for media. */
  public synchronized List<Output> outputs(boolean media) {
    if (remotes.isEmpty()) return List.of();
    List<Output> l = new ArrayList<>();
    for (Remote r : remotes.values()) {
      if (media && r.profiles.get(A2DP) != null) l.add(r.profiles.get(A2DP));
      if (r.profiles.get(HFP) != null) l.add(r.profiles.get(HFP));
    }
    return l;
  }

  /** The commands that make another process of the app know of the same devices. */
  public synchronized List<String[]> states() {
    List<String[]> l = new ArrayList<>();
    List<Remote> inOrder = new ArrayList<>(remotes.values());
    inOrder.sort(Comparator.comparingInt(r -> r.profiles.get(A2DP) == null ? 0 : r.profiles.get(A2DP).id));  // media plays on those that connect last
    for (Remote r : inOrder) {
      List<String> c = new ArrayList<>(List.of("bluetooth", r.connected ? "connect" : "pair", r.address,
          "profiles=" + (r.supported.isEmpty() ? "none" : names(r.supported).replace(' ', ',')), "class=" + Integer.toHexString(r.deviceClass)));
      if (!r.uuids.isEmpty()) c.add("uuids=" + String.join(",", r.uuids.stream().map(UUID::toString).toList()));
      if (r.battery >= 0) c.add("battery=" + r.battery);
      c.addAll(List.of(("name=" + r.name).split(" ")));
      l.add(c.toArray(String[]::new));
    }
    return l;
  }

  // ---------------------------------------------------------------- the command

  /** What `bluetooth A[1] ...` was asked when that word is about devices, or null. */
  public String command(String[] a) {
    switch (a[1]) {
      case "devices" -> {
        return a.length == 2 ? describe() : Answers.failed(USAGE);
      }
      case "rfcomm" -> {
        return sockets.command(a);
      }
      case "connect", "pair", "disconnect", "forget", "battery" -> {
        String address = a.length > 2 ? a[2].toUpperCase(Locale.ROOT) : "";
        if (!address.matches("([0-9A-F]{2}:){5}[0-9A-F]{2}")) return Answers.failed(USAGE);
        if (a[1].matches("connect|pair")) return connect(address, a);
        if (a.length != (a[1].equals("battery") ? 4 : 3)) return Answers.failed(USAGE);
        Remote r = remote(address);
        if (r == null) return Answers.failed("error: no device " + address + " is paired (bluetooth connect)");
        if (a[1].equals("forget")) {
          forget(address);
          return "ok (forgotten)";
        }
        if (!r.connected) return Answers.failed("error: " + address + " is not connected");
        if (a[1].equals("disconnect")) {
          disconnect(r);
          return "ok (disconnected)";
        }
        int level = level(a[3]);
        if (level < 0) return Answers.failed("error: the battery is 0 to 100");
        battery(r, level);
        return "ok (battery " + level + ")";
      }
      default -> {
        return null;
      }
    }
  }

  private static int level(String s) {
    return s.matches("[0-9]{1,3}") && Integer.parseInt(s) <= 100 ? Integer.parseInt(s) : -1;
  }

  /** `N devices; ADDR "NAME" connected (a2dp hfp), battery 70; ADDR ...`. */
  private synchronized String describe() {
    StringBuilder b = new StringBuilder(remotes.size() + (remotes.size() == 1 ? " device" : " devices"));
    for (Remote r : remotes.values()) {
      b.append("; ").append(r.address).append(" \"").append(r.name).append("\" ").append(r.connected ? "connected" : "disconnected");
      if (r.connected) b.append(" (").append(r.profiles.isEmpty() ? "no profile" : names(r.profiles.keySet())).append(')');
      if (r.battery >= 0) b.append(", battery ").append(r.battery);
    }
    return b.toString();
  }

  private static String names(Set<Integer> profiles) {
    List<String> l = new ArrayList<>();
    for (int p : profiles) l.add(p == A2DP ? "a2dp" : "hfp");
    return String.join(" ", l);
  }

  private static UUID uuid(String s) {
    if (s.matches("[0-9a-fA-F]{4}")) s = "0000" + s;
    if (s.matches("[0-9a-fA-F]{8}")) s += "-0000-1000-8000-00805f9b34fb";
    if (!s.matches("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")) throw new IllegalArgumentException("not a UUID: " + s);
    return UUID.fromString(s);
  }

  // ---------------------------------------------------------------- connecting

  private String connect(String address, String[] a) {
    boolean link = a[1].equals("connect");
    if (link && !stack.on()) return Answers.failed("error: Bluetooth is off (bluetooth on)");
    Remote before = remote(address);
    Set<Integer> profiles = new LinkedHashSet<>(before != null ? before.supported : List.of(A2DP, HFP));
    Set<UUID> uuids = new LinkedHashSet<>();
    String name = null;
    int battery = -1, deviceClass = -1;
    for (int i = 3; i < a.length; i++) {
      String value = a[i].substring(a[i].indexOf('=') + 1);
      try {
        if (a[i].startsWith("name=")) {
          // The rest of the line: a name has spaces.
          name = String.join(" ", Arrays.asList(a).subList(i, a.length)).substring("name=".length()).trim();
          break;
        } else if (a[i].startsWith("profiles=")) {
          profiles.clear();
          for (String p : value.equals("none") ? new String[0] : value.split(",")) {
            profiles.add(switch (p) {
              case "a2dp" -> A2DP;
              case "hfp" -> HFP;
              default -> throw new IllegalArgumentException("profiles are a2dp and hfp, not " + p);
            });
          }
        } else if (link && a[i].startsWith("battery=")) {
          battery = level(value);
          if (battery < 0) throw new IllegalArgumentException("the battery is 0 to 100");
        } else if (a[i].startsWith("uuids=")) {
          for (String u : value.split(",")) uuids.add(uuid(u));
        } else if (a[i].startsWith("class=")) {
          if (!value.matches("(0[xX])?[0-9a-fA-F]{1,6}")) throw new IllegalArgumentException("a class is up to six hex digits, not " + value);
          deviceClass = Integer.parseInt(value.replaceFirst("^0[xX]", ""), 16);
        } else {
          return Answers.failed(USAGE);
        }
      } catch (IllegalArgumentException e) {
        return Answers.failed("error: " + e.getMessage());
      }
    }

    Remote r;
    boolean known, fresh, first;
    synchronized (this) {
      known = remotes.containsKey(address);
      first = remotes.values().stream().allMatch(o -> o.profiles.isEmpty());
      r = remotes.computeIfAbsent(address, Remote::new);
      if (name != null && !name.isEmpty()) r.name = name;
      if (r.name == null) r.name = "Bluetooth " + address.substring(12).replace(":", "");
      if (profiles.contains(A2DP)) r.uuids.addAll(List.of(uuid("110b"), uuid("110e")));  // audio sink, AVRCP
      if (profiles.contains(HFP)) r.uuids.add(uuid("111e"));  // hands-free
      r.uuids.addAll(uuids);
      if (deviceClass >= 0) r.deviceClass = deviceClass;
      if (r.deviceClass == 0) r.deviceClass = profiles.isEmpty() ? UNCATEGORIZED : HEADPHONES;
      r.supported = new LinkedHashSet<>(r.profiles.keySet());  // one that stays connected keeps those it has
      r.supported.addAll(profiles);
      fresh = link && !r.connected;
      if (link) r.connected = true;
      profiles.removeAll(r.profiles.keySet());
    }
    stack.changed(r);
    if (!known) {
      stack.bond(r, BOND_NONE, BONDING);
      stack.bond(r, BONDING, BONDED);
    }
    if (!link) return "ok (paired)";
    if (fresh) stack.link(r, true);
    boolean adapter = first && !profiles.isEmpty();
    if (adapter) stack.adapter(r, DISCONNECTED, CONNECTING);
    for (int p : profiles) {
      stack.profile(r, p, DISCONNECTED, CONNECTING);
      Output o;
      synchronized (this) {
        if (!r.connected) return Answers.failed("error: " + address + " disconnected meanwhile");  // the app turned Bluetooth off, or removed it
        o = new Output(nextOutput++, p, r.name, address);
        r.profiles.put(p, o);
      }
      stack.profile(r, p, CONNECTING, CONNECTED);
      stack.output(o, true);
    }
    if (adapter) stack.adapter(r, CONNECTING, CONNECTED);
    if (profiles.contains(A2DP)) stack.routed();
    if (battery >= 0) battery(r, battery);
    return "ok (connected)";
  }

  /** The device went: it was turned off, is out of range, or the adapter shuts down. */
  private void disconnect(Remote r) {
    Map<Integer, Output> profiles;
    boolean playing;
    synchronized (this) {
      if (!r.connected) return;
      Output media = media();
      playing = media != null && media == r.profiles.get(A2DP);
      r.connected = false;
      profiles = new LinkedHashMap<>(r.profiles);
      r.profiles.clear();
    }
    sockets.gone(r.address);
    if (playing) stack.noisy();  // not when media stays on another's
    for (Output o : profiles.values()) stack.output(o, false);
    for (int p : profiles.keySet()) {
      stack.profile(r, p, CONNECTED, DISCONNECTING);
      stack.profile(r, p, DISCONNECTING, DISCONNECTED);
    }
    if (!profiles.isEmpty() && connected(A2DP).isEmpty() && connected(HFP).isEmpty()) {
      stack.adapter(r, CONNECTED, DISCONNECTING);
      stack.adapter(r, DISCONNECTING, DISCONNECTED);
    }
    if (profiles.containsKey(A2DP)) stack.routed();
    battery(r, -1);
    stack.changed(r);
    stack.link(r, false);
  }

  /** The adapter is about to be off: no link survives it. The devices stay paired. */
  public void adapterOff() {
    for (Remote r : all()) disconnect(r);
  }

  /** The pairing is removed, by the command or by removeBond(): false where ADDRESS is none of these. */
  public boolean forget(String address) {
    Remote r = remote(address);
    if (r == null) return false;
    disconnect(r);
    synchronized (this) {
      if (!remotes.remove(address, r)) return false;
    }
    stack.bond(r, BONDED, BOND_NONE);
    return true;
  }

  private void battery(Remote r, int level) {
    if (r.battery == level) return;
    r.battery = level;
    stack.battery(r);
  }
}
