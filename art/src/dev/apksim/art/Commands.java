package dev.apksim.art;

import java.awt.image.BufferedImage;
import java.awt.image.DataBufferInt;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.FileSystemException;
import java.nio.file.Path;
import java.util.*;

/** Input and inspection commands of the control channel. Touches and keys go through the windows as a device's do. */
final class Commands {
  private final Framework fw;
  private long fpsStart = System.nanoTime();
  private int fpsFrames;
  private final Vm vm;
  /** The fingers of the touch command that are down. */
  private long down = -1;
  private final TreeMap<Integer, float[]> fingers = new TreeMap<>();

  private final BackGesture gesture;
  private Screen remoteGesture;
  Commands(Framework fw) {
    this.fw = fw;
    vm = fw.vm;
    gesture = new BackGesture(fw);
  }

  /** The Back button or gesture: the keyboard first, then the window in front. */
  void back() {
    if (fw.ime) {
      fw.keyboard(false);
      return;
    }
    Screen s = fw.stack.peek();
    if (s == null) return;
    Win top = fw.windows.top();
    if (top != null && top.focus instanceof Widget) {
      boolean used = top.root.dispatchKeyEventPreIme(Keys.make(vm, 0, 4, 0));
      if (top.root.dispatchKeyEventPreIme(Keys.make(vm, 1, 4, 0)) || used) return;
    }
    if (top != null && top.mode != null) { top.mode.finish(); return; }
    if (top != null && top.phone != null && top.phone.dialog != null) { top.phone.dialog.back(); return; }
    if (top != null && top != s.window.win) { // a popup takes the key
      Keys press = Keys.make(vm, 0, 4, 0);
      boolean used = top.root.vKey(press);
      used |= top.root.vKey(Keys.make(vm, 1, 4, 0));
      if (used) return;
      if (top.outside != null) { top.outside.run(); return; }
    }
    s.back();
  }

  private static final Map<String, Integer> CODES = new HashMap<>();
  static {
    for (int code = 0; code <= Keys.getMaxKeyCode(); code++) {
      String name = Keys.keyCodeToString(code);
      if (name.startsWith("KEYCODE_")) CODES.put(name.substring(8), code);
    }
  }

  ScriptInput script;

  boolean scriptBusy() {
    return script != null && script.busy();
  }

  /** Returns null when the key specification is valid, else the error message. */
  static String validateKey(String arg) {
    String[] parts = arg.toUpperCase(Locale.ROOT).split("\\s+");
    Integer known = CODES.get(parts[0].startsWith("KEYCODE_") ? parts[0].substring(8) : parts[0]);
    if (known == null) return "error: unsupported key";
    for (int i = 1; i < parts.length; i++) switch (parts[i]) {
      case "SHIFT", "ALT", "CTRL", "META", "CAPSLOCK", "NUMLOCK" -> {}
      default -> { if (!parts[i].matches("[1-9][0-9]{0,2}")) return "error: usage: key NAME [COUNT] [ctrl|shift|alt|meta|numlock|capslock]"; }
    }
    return null;
  }

  String key(String arg) {
    String[] parts = arg.toUpperCase(Locale.ROOT).split("\\s+");
    Integer known = CODES.get(parts[0].startsWith("KEYCODE_") ? parts[0].substring(8) : parts[0]);
    if (known == null) return "error: unsupported key";
    int code = known, count = 1, held = 0;
    for (int i = 1; i < parts.length; i++) switch (parts[i]) { // the key itself and its left side
      case "SHIFT" -> held |= 0x41;
      case "ALT" -> held |= 0x12;
      case "CTRL" -> held |= 0x3000;
      case "META" -> held |= 0x30000;
      case "CAPSLOCK" -> held |= 0x100000;
      case "NUMLOCK" -> held |= 0x200000;
      default -> { if (!parts[i].matches("[1-9][0-9]{0,2}")) return "error: usage: key NAME [COUNT] [ctrl|shift|alt|meta|numlock|capslock]"; count = Integer.parseInt(parts[i]); }
    }
    for (int i = 0; i < count && !fw.finished(); i++) press(code, held);
    return "ok";
  }
  private void press(int code, int held) {
    if (ArtRecorder.inputOn && vm.recorder != null) vm.recorder.recordKey(code, held, fw.input.isPasswordInput());
    if (held == 0 && fw.launcher.handleSystemKey(code)) return;
    if (fw.launcher.isShown()) {
      fw.launcher.key(code);
      return;
    }
    if (code == 4) {
      back();
      return;
    }
    if (held == 0 && (code == 67 && fw.input.backspace() || code == 66 && fw.input.enter())) return;
    fw.windows.key(code, held);
  }

  // ---- touches ----

  /** When the fingers were where they are now. A screen that falls behind still learns the pace they really had. */
  private long at = Long.MAX_VALUE;

  private boolean send(int action, int index) { return send(action, index, false); }

  /** {@code named}: an up whose command gave the finger's id. Who sends a move records it. */
  private boolean send(int action, int index, boolean named) {
    int n = fingers.size(), i = 0;
    if (n == 0) return false; // the app left the screen or restarted meanwhile, which ended the touch
    int[] ids = new int[n];
    float[] xs = new float[n], ys = new float[n];
    for (var e : fingers.entrySet()) {
      ids[i] = e.getKey();
      xs[i] = e.getValue()[0];
      ys[i++] = e.getValue()[1];
    }
    if (action != 2) record(action, action != 1 ? ids[index] : named ? ids[index] + 1 : 0, xs[index], ys[index]);
    return fw.windows.touch(action | index << 8, down, Math.min(at, fw.now()), ids, xs, ys);
  }
  private void record(int action, int v, float x, float y) {
    if (ArtRecorder.inputOn && vm.recorder != null) vm.recorder.recordTouch(action, v, x, y);
  }
  private void turn(long until) {
    fw.tick();
    try { Pacing.sleepUntil(until); }
    catch (InterruptedException e) { Thread.currentThread().interrupt(); }
  }

  void tap(float x, float y) {
    down = fw.now();
    fingers.clear();
    fingers.put(0, new float[]{x, y});
    send(0, 0);
    if (!fw.finished()) { fw.tick(); send(1, 0); }
    fingers.clear();
    down = -1;
    if (!fw.finished()) fw.tick(); // a click is posted, and its effect belongs to the answer
  }

  void startGesture(float[][] from) {
    down = at = fw.now();
    fingers.clear();
    for (int i = 0; i < from.length; i++) {
      fingers.put(i, from[i].clone());
      send(i == 0 ? 0 : 5, i);
    }
  }

  boolean stepGesture(float[][] from, float[][] to, int step, int steps, int ms) {
    if (fingers.isEmpty()) return false;
    int n = from.length;
    for (int i = 0; i < n; i++) {
      float[] point = fingers.get(i);
      if (point == null) return false;
      for (int axis = 0; axis < 2; axis++) point[axis] = from[i][axis] + (to[i][axis] - from[i][axis]) * step / steps;
      record(i == n - 1 ? 2 : ArtRecorder.POINTER_MOVE, i, point[0], point[1]);
    }
    at = down + (long) ms * step / steps;
    send(2, 0);
    return true;
  }

  void finishGesture(int n) {
    if (!fingers.isEmpty()) {
      for (int i = n - 1; i >= 0 && !fw.finished(); i--) {
        if (fingers.containsKey(i)) {
          send(i == 0 ? 1 : 6, i);
          fingers.remove(i);
        }
      }
    }
    fingers.clear();
    at = Long.MAX_VALUE;
    down = -1;
  }

  /** Fingers move in steps of a frame of the display, at the pace of the clock, so that velocities are those of the gesture. */
  private void move(float[][] from, float[][] to, int ms) {
    int steps = (int) Math.max(1, ms * 1_000_000L / fw.frameNanos());
    long start = System.nanoTime();
    startGesture(from);
    for (int step = 1; step <= steps && !fw.finished(); step++) {
      turn(start + step * (ms * 1_000_000L / steps));
      ArtWatchdog w = vm.watchdog;
      if (w != null) w.beat();
      if (!stepGesture(from, to, step, steps, ms)) break;
    }
    finishGesture(from.length);
  }

  void cancelInput() {
    if (down >= 0) touch(new String[]{"cancel", "0", "0"});
    fw.launcher.touch(new String[]{"cancel", "0", "0"});
    gesture.handoff();
    Screen child = remoteGesture;
    remoteGesture = null;
    if (child != null && !child.remoteEnded && fw.stack.contains(child))
      vm.processes.control(child, "backgesture", "backgesture cancel");
  }

  private static final String TOUCH_USAGE = "error: usage: touch down|move|up|cancel|second-down|second-up X Y [ID], second-down|second-up X Y ID [OTHER_ID X Y]...";

  void dropTouch() {
    fingers.clear();
    down = -1;
    at = Long.MAX_VALUE;
  }

  /**
   * A press held and moved step by step by the caller. Any finger can be the first, and any can lift before the others.
   * A finger that comes or lifts can bring where the others are by then, in the same event. A wrong line does nothing.
   */
  private String touch(String[] a) {
    if (a.length == 0) return TOUCH_USAGE;
    try {
      if (a[0].equals("move")) return moveTouch(a);
      if (a.length == 1 && a[0].equals("cancel")) {
        if (down < 0) return "error: no touch is down";
        send(3, 0);
        dropTouch();
        return "ok";
      }
      boolean named = a.length > 3, second = a[0].equals("second-down") || a[0].equals("second-up");
      if (a.length < 3 || named && (second ? (a.length - 4) % 3 != 0 : a.length > 4 || a[0].equals("cancel"))) return TOUCH_USAGE;
      float x = finite(a[1]), y = finite(a[2]);
      switch (a[0]) {
        case "down" -> {
          if (down >= 0) return "error: a touch is already down";
          int id = named ? Integer.parseInt(a[3]) : 0;
          if (id < 0 || id > 31) return "error: pointer id must be 0 to 31";
          down = fw.now();
          fingers.clear();
          fingers.put(id, new float[]{x, y});
          send(0, 0);
        }
        case "second-down" -> {
          if (down < 0) return "error: no touch is down";
          int id = named ? Integer.parseInt(a[3]) : 1;
          if (id < 0 || id > 31 || fingers.containsKey(id)) return "error: pointer " + id + " is not free";
          String wrong = wrongFingers(a, 4, id);
          if (wrong != null) return wrong;
          placeFingers(a, 4, false);
          fingers.put(id, new float[]{x, y});
          send(5, fingers.headMap(id).size());
        }
        case "second-up" -> {
          if (down < 0) return "error: no touch is down";
          int id = named ? Integer.parseInt(a[3]) : 1;
          if (!fingers.containsKey(id)) return "error: pointer " + id + " is not down";
          if (fingers.size() == 1) return "error: cannot lift the last finger with second-up";
          String wrong = wrongFingers(a, 4, id);
          if (wrong != null) return wrong;
          placeFingers(a, 4, false);
          place(id, x, y);
          send(6, fingers.headMap(id).size());
          fingers.remove(id);
        }
        case "up" -> {
          if (down < 0) return "error: no touch is down";
          if (named) {
            int id = Integer.parseInt(a[3]);
            if (!fingers.containsKey(id)) return "error: pointer " + id + " is not down";
            if (fingers.size() > 1) return "error: pointer " + id + " is not the only finger down";
          }
          // Without an ID the whole gesture ends. The lowest finger that is still down moves to X,Y first, then lifts last.
          place(fingers.firstKey(), x, y);
          if (fingers.size() > 1) record(ArtRecorder.POINTER_MOVE, fingers.firstKey(), x, y); // the others lift with it there
          while (fingers.size() > 1) { int last = fingers.lastKey(); send(6, fingers.size() - 1); fingers.remove(last); }
          send(1, 0, named);
          dropTouch();
        }
        case "cancel" -> {
          if (down < 0) return "error: no touch is down";
          send(3, 0);
          dropTouch();
        }
        default -> { return TOUCH_USAGE; }
      }
      return "ok";
    } catch (NumberFormatException e) { return "error: invalid touch arguments"; }
  }

  /** move id ID X Y [ID X Y]... names every finger, move X Y [ID X Y]... begins with pointer 0. */
  private String moveTouch(String[] a) {
    boolean named = a.length >= 2 && a[1].equals("id");
    int rest = named ? 5 : 3; // where the fingers after the first one begin
    if (down < 0) return "error: no touch is down";
    if (a.length < rest || (a.length - rest) % 3 != 0)
      return named ? "error: usage: touch move id ID X Y [ID X Y]..." : "error: usage: touch move X Y [ID X Y]...";
    int id = named ? Integer.parseInt(a[2]) : 0;
    if (!fingers.containsKey(id)) return "error: pointer " + id + " is not down";
    float x = finite(a[rest - 2]), y = finite(a[rest - 1]);
    String wrong = wrongFingers(a, rest, id);
    if (wrong != null) return wrong;
    place(id, x, y);
    record(a.length == rest ? 2 : ArtRecorder.POINTER_MOVE, id, x, y);
    placeFingers(a, rest, true);
    send(2, 0);
    return "ok";
  }

  /** What is wrong with the ID X Y from an argument on, null for nothing. {@code not}: a finger that they cannot name. */
  private String wrongFingers(String[] a, int from, int not) {
    int seen = not >= 0 && not < 32 ? 1 << not : 0;
    for (int k = from; k < a.length; k += 3) {
      int id = Integer.parseInt(a[k]);
      if (id == not || id >= 0 && id < 32 && (seen & 1 << id) != 0) return "error: pointer " + id + " is named twice";
      if (!fingers.containsKey(id)) return "error: pointer " + id + " is not down";
      seen |= 1 << id;
      finite(a[k + 1]);
      finite(a[k + 2]);
    }
    return null;
  }

  /** {@code move}: the last one's place is recorded as the move that all go out with. */
  private void placeFingers(String[] a, int from, boolean move) {
    for (int k = from; k < a.length; k += 3) {
      int id = Integer.parseInt(a[k]);
      float x = Float.parseFloat(a[k + 1]), y = Float.parseFloat(a[k + 2]);
      place(id, x, y);
      record(move && k + 3 == a.length ? 2 : ArtRecorder.POINTER_MOVE, id, x, y);
    }
  }

  private static float finite(String number) {
    float value = Float.parseFloat(number);
    if (!Float.isFinite(value)) throw new NumberFormatException(number);
    return value;
  }

  private void place(int id, float x, float y) {
    float[] point = fingers.get(id);
    point[0] = x;
    point[1] = y;
  }

  static int[] numbers(String arg, int min, int max) {
    String[] parts = arg.trim().split("\\s+");
    if (parts.length < min || parts.length > max) return null;
    int[] out = new int[parts.length];
    try { for (int i = 0; i < out.length; i++) out[i] = Math.round(Float.parseFloat(parts[i])); }
    catch (NumberFormatException e) { return null; }
    return out;
  }

  private void write(Path path, boolean withSkin) throws IOException {
    BufferedImage rendered = fw.render();
    BufferedImage framed = null;
    try {
      BufferedImage image = rendered;
      if (withSkin) {
        framed = ArtSkin.of(vm).composite(fw, rendered);
        if (framed != null) image = framed;
      }
      Files.createDirectories(path.toAbsolutePath().getParent());
      try (var file = Files.newOutputStream(path); var out = new javax.imageio.stream.MemoryCacheImageOutputStream(file)) {
        if (!javax.imageio.ImageIO.write(image, "png", out)) throw new IOException("No PNG writer");
      }
    } catch (FileSystemException refused) {
      if (!Boolean.getBoolean("apksim.sandbox")) throw refused;
      throw new IOException("cannot write " + path.toAbsolutePath() + ". The sandbox takes a .png in an existing folder under /tmp or in "
          + System.getProperty("apksim.state") + "/screenshots", refused);
    } finally {
      Scratch.done(rendered);
    }
  }

  /**
   * Rasterizes the current screen as a window would, without the PNG that shot makes. The checksum tells a client
   * whether the pixels changed, so it can time a tap to the first frame that shows its effect.
   */
  private String redraw() {
    BufferedImage image = fw.render();
    try { return "ok drawn=" + Integer.toHexString(Arrays.hashCode(((DataBufferInt) image.getRaster().getDataBuffer()).getData())); }
    finally { Scratch.done(image); }
  }

  // Only the host process owns the launcher. A stopped child must not consume
  // home-screen input or answer inspection requests for the visible launcher.
  private boolean launcherHandles(String verb, String arg) {
    if (!fw.launcher.enabled()) return false;
    if (fw.launcher.isShown()) return !verb.equals("permission");
    if (!verb.equals("key")) return false;
    String key = arg.split(" ", 2)[0].toUpperCase(Locale.ROOT);
    if (key.startsWith("KEYCODE_")) key = key.substring(8);
    return key.equals("HOME") || fw.launcher.watch() && key.equals("STEM_PRIMARY");
  }

  String command(String line) throws IOException {
    fw.tick();
    if (fw.finished()) return "error: no activity";
    Screen s = fw.stack.peek();
    int space = line.indexOf(' ');
    String verb = space < 0 ? line : line.substring(0, space);
    String arg = space < 0 ? "" : line.substring(space + 1);
    if (!fw.launcher.enabled() && fw.plugins != null) {
      String response = fw.plugins.wearCommand(verb, arg);
      if (response != null) return response;
    }
    if (s == null && !fw.launcher.isShown()
        && !(verb.equals("shot") && fw.plugins != null && fw.plugins.showingWear())) switch (verb) {
      case "back", "backgesture", "key", "tap", "tap-text", "touch", "hover", "wheel", "rotary", "swipe", "drag", "pinch",
           "type", "type64", "keyboard", "ui", "nodes", "insets", "viewtree", "shot", "redraw", "recreate",
           "process-death" -> { return "error: no activity"; }
      case "home", "resume", "lock", "unlock" -> { if (!fw.launcher.enabled()) return "error: no activity"; }
    }
    if (fw.behind.refuses(verb)) return "error: the app is behind the home screen (resume brings it back)";
    if (s != null && s.remote != null && !s.remoteEnded && !launcherHandles(verb, arg)) {
      String remote = vm.processes.control(s, verb, line);
      if (remote != null) {
        if (verb.equals("backgesture")) {
          if (remote.startsWith("target=")) remoteGesture = remote.endsWith("animated=1") ? s : null;
          else if (arg.equals("cancel") || arg.equals("commit")) remoteGesture = null;
        }
        return remote;
      }
    }
    if (vm.recorder != null) {
      if (verb.equals("tap") || verb.equals("tap-text") || verb.equals("swipe") || verb.equals("drag")
          || verb.equals("pinch") || verb.equals("touch") || verb.equals("key") || verb.equals("type")
          || verb.equals("type64") || verb.equals("back") || verb.equals("open") || verb.equals("paste")) {
        vm.recorder.maybeCheckpoint(fw, true);
      }
      if (ArtRecorder.inputOn && !verb.equals("tap") && !verb.equals("tap-text") && !verb.equals("swipe")
          && !verb.equals("drag") && !verb.equals("pinch") && !verb.equals("touch") && !verb.equals("key")
          && !verb.equals("type") && !verb.equals("type64")) {
        vm.recorder.recordCommand(verb.equals("pick-device") ? "pick" : verb, arg);
      }
    }
    switch (verb) {
      case "home" -> fw.behind.leave(true);
      case "resume" -> {
        if (fw.stack.isEmpty() && fw.launcher.enabled()) return "error: no activity";
        fw.behind.back();
      }
      case "lock" -> fw.behind.lock();
      case "unlock" -> fw.behind.back();
      case "launcher" -> { return fw.launcher.launcherCommand(arg); }
      case "notifications" -> { return fw.launcher.notificationsCommand(arg); }
      case "tile" -> { return ArtWearTiles.of(vm).command(arg); }
      case "widget" -> { return ArtWidgets.command(vm, arg); }
      case "watchface" -> { return ArtWearWatchFaces.of(vm).command(arg); }
      case "complication" -> { return ArtWearComplications.of(vm).command(arg); }
      case "rotary" -> {
        float delta;
        try { delta = Float.parseFloat(arg.trim()); }
        catch (NumberFormatException e) { return "error: usage: rotary DELTA"; }
        if (fw.launcher.isShown()) {
          fw.launcher.rotary(delta);
        } else {
          Win win = fw.windows.top();
          if (win != null) {
            Motion m = Motion.make(vm, 8, fw.now(), fw.now(), fw.width / 2f - win.x, fw.height / 2f - win.y);
            m.source = 0x400000; // SOURCE_ROTARY_ENCODER
            m.scrollY = -delta;
            m.rawX = win.x;
            m.rawY = win.y;
            win.root.vGeneric(m);
          }
        }
      }
      case "process-death" -> { // every activity is made again from its saved state, and nothing it retained is kept
        boolean away = fw.behind.away;
        fw.behind.leave(true);
        for (Screen each : fw.stack) each.recreate = each.forgotten = true;
        vm.callStatic("Landroid/media/MediaRecorder;", "processDied", "()V");
        if (!away) fw.behind.back();
      }
      case "camera" -> { return Camera.of(vm).command(arg); }
      case "mic" -> { return Microphone.of(vm).command(arg); }
      case "sensor", "thermal", "location", "network", "bluetooth", "biometrics" -> { return device(vm, verb, arg); }
      case "push" -> { return Broadcasts.of(vm).push(arg); }
      case "ble" -> { return Bluetooth.ble(vm, arg); }
      case "health" -> { return HealthConnect.of(vm).command(vm, arg); }
      case "autofill" -> { return SignIn.command(vm, arg); }
      case "timezone" -> { return timezone(vm, arg.trim()); }
      case "animscale" -> {
        if (arg.isEmpty()) return Float.toString(fw.animScale);
        try {
          fw.animScale = Float.parseFloat(arg.trim());
        } catch (NumberFormatException e) {
          return "error: usage: animscale N";
        }
        if (vm.processes != null) vm.processes.deviceChanged("animscale", arg, "ok");
        return "ok";
      }
      case "clock" -> {
        if (arg.isEmpty()) return java.time.Instant.ofEpochMilli(vm.currentTimeMillis()).toString();
        try {
          long targetMs = java.time.Instant.parse(arg.trim()).toEpochMilli();
          vm.clockOffset = targetMs - System.currentTimeMillis();
          if (fw.launcher.isShown()) fw.dirty = true;
        } catch (Exception e) {
          return "error: usage: clock ISO-8601";
        }
        if (vm.processes != null) vm.processes.deviceChanged("clock", arg, "ok");
        return "ok";
      }
      case "jobs" -> {
        if (arg.startsWith("run ")) {
          int id;
          try { id = Integer.parseInt(arg.substring(4).trim()); }
          catch (NumberFormatException e) { return "error: usage: jobs [run ID]"; }
          String local = Jobs.of(vm).runNow(id);
          if (local != null) return local;
          if (vm.processes != null) {
            String failure = null;
            for (var e : vm.processes.queryWork(new String[]{"jobs", "run", String.valueOf(id)}).entrySet()) {
              if (e.getValue() == null || e.getValue().isEmpty()) continue;
              String answer = "[" + e.getKey() + "] " + e.getValue();
              // A busy activity process must not hide the scheduler's successful reply.
              if (e.getValue().startsWith("ran job ")) return answer;
              failure = answer;
            }
            if (failure != null) return failure;
          }
          return "error: no job " + id;
        }
        StringBuilder sb = new StringBuilder();
        String own = Jobs.of(vm).describe();
        if (!own.isEmpty()) sb.append(own);
        if (vm.processes != null) {
          for (var e : vm.processes.queryWork(new String[]{"jobs"}).entrySet()) {
            if (e.getValue() == null || e.getValue().isEmpty()) continue;
            for (String row : e.getValue().split("\n")) {
              if (sb.length() > 0) sb.append("; ");
              sb.append('[').append(e.getKey()).append("] ").append(row);
            }
          }
        }
        return sb.length() == 0 ? "none" : sb.toString().replace('\n', ';');
      }
      case "services" -> {
        StringBuilder sb = new StringBuilder();
        String own = Services.of(vm).describe();
        if (!own.isEmpty()) sb.append(own);
        if (vm.processes != null) {
          for (var e : vm.processes.queryWork(new String[]{"services"}).entrySet()) {
            if (e.getValue() == null || e.getValue().isEmpty()) continue;
            for (String row : e.getValue().split("\n")) {
              if (sb.length() > 0) sb.append("; ");
              sb.append('[').append(e.getKey()).append("] ").append(row);
            }
          }
        }
        return sb.length() == 0 ? "none" : sb.toString().replace('\n', ';');
      }
      case "sysbars" -> { return ScreenStream.sysbars(fw); }
      case "system" -> {
        if (fw.peers != null) return fw.peers.command(arg);
        if (arg.startsWith("broadcast ")) {
          byte[] raw = Base64.getDecoder().decode(arg.substring(10).trim());
          int n = vm.processes != null ? vm.processes.peerBroadcast(raw) : 0;
          return "ok " + n;
        }
        return "error: unsupported system command";
      }
      case "tabshell" -> {
        if (!arg.startsWith("full ")) return "error: usage: tabshell full BASE64";
        String shell = new String(Base64.getDecoder().decode(arg.substring(5).trim()), java.nio.charset.StandardCharsets.UTF_8).trim();
        byte[] out;
        int exit = 0;
        try { out = new AdbShell(vm, null).run(shell); }
        catch (AdbTools.Exit e) {
          exit = e.status;
          out = (e.out != null ? e.out : e.getMessage() + "\n").getBytes(java.nio.charset.StandardCharsets.UTF_8);
        } catch (IOException e) {
          exit = 1;
          out = (e.getMessage() + "\n").getBytes(java.nio.charset.StandardCharsets.UTF_8);
        }
        return "ok " + exit + " " + Base64.getEncoder().encodeToString(out);
      }
      case "fold" -> {
        String reply = ArtFold.of(vm).command(vm, arg);
        if (vm.processes != null && reply.equals("ok")) vm.processes.deviceChanged(verb, arg, reply);
        return reply;
      }
      case "bars" -> { return ArtSystemBars.of(vm).command(vm, arg); }
      case "gaps" -> { return arg.isBlank() ? fw.gaps.command() : "error: usage: gaps"; }
      case "sysfs" -> { return ArtSysfs.of(vm).command(arg); }
      case "skin" -> { return ArtSkin.of(vm).command(fw, arg); }
      case "touchmode" -> {
        String t = arg.trim();
        if (t.isEmpty()) return "touch mode " + (fw.windows.touchMode ? "on" : "off")
            + (fw.targetSdk() < 28 ? " (focus always assigned)" : "");
        if (t.equals("on") || t.equals("off")) {
          fw.windows.touchMode(t.equals("on"));
          return "ok";
        }
        return "error: usage: touchmode [on|off]";
      }
      case "ambient" -> { return ambient(vm, arg); }
      case "device", "rotate", "locale", "fontscale", "appearance" -> { return device(vm, verb, arg); }
      case "config" -> {
        return "mBounds=Rect(0, 0 - " + fw.width + ", " + fw.height + ") " + fw.dpi + "dpi "
            + vm.resources.locale().toLanguageTag() + " " + Configs.of(vm).description()
            + " fontScale=" + fw.fontScale + " night=" + (fw.context.nightMode == 2) + " rotation=" + fw.rotation;
      }
      case "display" -> {
        return "width=" + fw.width + " height=" + fw.height + " densityDpi=" + fw.dpi + " refreshHz=" + fw.displayHz;
      }
      case "maxfps" -> {
        if (!arg.isEmpty()) {
          try {
            int fps = Integer.parseInt(arg.trim());
            if (fps < 1 || fps > 120) return "error: maxfps takes 1-120";
            fw.setMaxFps(fps);
          } catch (NumberFormatException e) { return "error: maxfps takes 1-120"; }
        }
        return "maxfps " + fw.maxFps;
      }
      case "renderer" -> { return Gpu.status(); }
      case "frames" -> { return "frames=" + fw.frames() + " (guest UI frames), " + fw.pace.read(fw.frameNanos()); }
      case "fps" -> {
        long end = System.nanoTime();
        int count = fw.frames() - fpsFrames;
        String result = String.format(Locale.ROOT, "fps=%.1f frames=%d (guest UI frames)",
            count * 1e9 / Math.max(1, end - fpsStart), count);
        fpsStart = end;
        fpsFrames = fw.frames();
        return result;
      }
      case "activity" -> { return s == null ? "none" : s.name(); }
      case "pick", "pick-device" -> { return Pickers.of(vm).command(arg, verb.equals("pick-device")); }
      case "clipboard" -> { return AppCommands.clipboard(vm, arg); }
      case "memory" -> {
        String done = AppCommands.memory(fw, arg);
        if (vm.processes != null && done.equals("ok")) vm.processes.queryWork(new String[] {"memory", arg});
        return done;
      }
      case "windows" -> { return AppCommands.windows(fw); }
      case "tasks" -> { return AppCommands.tasks(fw, arg); }
      case "a11y" -> { return arg.isBlank() ? AppCommands.audit(fw) : "error: usage: a11y"; }
      case "alarms" -> { return AppCommands.work(vm, "alarms", GuestAlarms.of(vm).describe()); }
      case "clear-text" -> { return arg.isBlank() ? AppCommands.clearText(fw) : "error: usage: clear-text"; }
      case "paste" -> {
        // A copied password often ends with a line break, which would be Enter.
        String text = AppCommands.clipboardText(vm);
        text = text == null ? "" : text.replace("\n", "").replace("\r", "");
        if (!text.isEmpty()) {
          if (fw.launcher.isShown() ? !fw.launcher.type(text) : !fw.input.type(text)) return "error: no focused text field";
          if (vm.recorder != null) vm.recorder.recordType(text, fw.input.isPasswordInput(), true); // never what it says
          if (!fw.finished()) fw.tick();
        }
        return "pasted " + text.length() + " characters";
      }
      case "permission" -> { return fw.prompts.command(arg); }
      case "open" -> {
        String result = AdbShell.view(fw, arg);
        if (result.startsWith("error:")) return result;
      }
      case "stack" -> {
        StringJoiner result = new StringJoiner("; ");
        for (Screen entry : fw.stack) result.add(entry.name() + (s == entry ? "=resumed" : entry.started ? "=paused" : "=stopped"));
        return result.toString();
      }
      case "ui" -> { return vm.state(Inspection.class, unused -> new Inspection()).command(fw, arg); }
      case "trace" -> { return ArtTracer.command(vm, arg); }
      case "rec" -> {
        if (vm.recorder == null) vm.recorder = new ArtRecorder(vm, null, new ArtRecorder.Config());
        return vm.recorder.command(fw, arg);
      }
      case "nodes" -> {
        if (arg.isEmpty() || arg.equals("all")) return fw.nodes();
        if (arg.equals("tree") || arg.equals("tree ids"))
          return vm.state(Inspection.class, unused -> new Inspection()).nodesTree(fw, arg.equals("tree ids"));
        return "error: usage: nodes [all | tree [ids]]";
      }
      case "insets" -> { return Insets.dump(fw); }
      case "viewtree" -> { return ViewTree.dump(fw); }
      case "shot" -> {
        String trimmed = arg.trim();
        boolean withSkin = false;
        if (trimmed.startsWith("--skin ")) { withSkin = true; trimmed = trimmed.substring(7).trim(); }
        else if (trimmed.startsWith("--raw ")) { trimmed = trimmed.substring(6).trim(); }
        if (trimmed.isBlank() || trimmed.startsWith("--")) return "error: usage: shot [--skin|--raw] FILE.png";
        write(Standby.path(trimmed), withSkin);
      }
      case "restart" -> { return fw.restartFresh(arg); }
      case "diff" -> { return diffImages(arg); }
      case "redraw" -> { return redraw(); }
      case "type", "type64" -> {
        if (verb.equals("type64")) {
          try {
            arg = java.nio.charset.StandardCharsets.UTF_8.newDecoder().decode(
                java.nio.ByteBuffer.wrap(Base64.getDecoder().decode(arg))).toString();
          } catch (IllegalArgumentException | java.nio.charset.CharacterCodingException e) {
            return "error: expected base64 UTF-8 text";
          }
        }
        if (fw.launcher.isShown()) {
          if (fw.launcher.type(arg)) break;
          return "error: no focused text field";
        }
        if (fw.input.type(arg)) {
          if (ArtRecorder.inputOn && vm.recorder != null) {
            vm.recorder.recordType(arg, fw.input.isPasswordInput(), false);
          }
          break;
        }
        return "error: no focused text field";
      }
      case "pinch" -> {
        int[] n = numbers(arg, 4, 5);
        if (n == null) return "error: usage: pinch CX CY FROM TO [MS]";
        if (n[2] <= 0 || n[3] <= 0 || n.length == 5 && n[4] < 0) return "error: invalid pinch";
        float a = n[2] / 2f, b = n[3] / 2f;
        move(new float[][]{{n[0] - a, n[1]}, {n[0] + a, n[1]}}, new float[][]{{n[0] - b, n[1]}, {n[0] + b, n[1]}}, n.length == 5 ? n[4] : 300);
      }
      case "drag", "swipe" -> {
        int[] n = numbers(arg, 4, 5);
        if (n == null) return "error: usage: " + verb + " X Y X2 Y2 [MS]";
        if (n.length == 5 && n[4] < 0) return "error: negative duration";
        if (fw.launcher.isShown()) fw.launcher.swipe(n[0], n[1], n[2], n[3], n.length == 5 ? n[4] : 300);
        else move(new float[][]{{n[0], n[1]}}, new float[][]{{n[2], n[3]}}, n.length == 5 ? n[4] : 300);
      }
      case "wheel" -> {
        int[] n = numbers(arg, 3, 4);
        if (n == null) return "error: usage: wheel X Y DY [DX]";
        if (fw.launcher.isShown()) fw.launcher.rotary(-n[2]);
        else fw.windows.wheel(n[0], n[1], n.length == 4 ? n[3] : 0, n[2]);
      }
      case "hover" -> { // the mouse, with no button down
        int[] n = numbers(arg, 2, 2);
        if (n == null) return "error: usage: hover X Y";
        fw.windows.hover(n[0], n[1]);
      }
      case "touch" -> { return fw.launcher.isShown() ? fw.launcher.touch(arg.trim().split("\\s+")) : touch(arg.trim().split("\\s+")); }
      case "tap" -> {
        int[] n = numbers(arg, 2, 2);
        if (n == null) return "error: usage: tap X Y";
        if (fw.launcher.isShown()) fw.launcher.tap(n[0], n[1]);
        else tap(n[0], n[1]);
      }
      case "tap-text" -> {
        if (arg.isBlank()) return "error: usage: tap-text TEXT";
        int[] at = fw.launcher.isShown() ? fw.launcher.match(arg) : fw.windows.match(arg);
        if (at == null) return "error: not found: " + arg;
        if (fw.launcher.isShown()) fw.launcher.tap(at[0], at[1]);
        else tap(at[0], at[1]);
        return "tapped " + at[0] + "," + at[1];
      }
      case "back" -> {
        if (fw.launcher.isShown()) fw.launcher.back();
        else back();
        if (!fw.finished()) fw.tick();
      }
      case "backgesture" -> { return gesture.command(arg); }
      case "recreate" -> fw.recreateStack();
      case "key" -> { return key(arg); }
      case "logcat" -> {
        if (!arg.equals("on") && !arg.equals("off")) return "error: usage: logcat on|off";
        fw.logs = arg.equals("on");
      }
      case "keyboard" -> {
        switch (arg) {
          case "soft on" -> fw.soft = true;
          case "soft off" -> { fw.keyboard(false); fw.soft = false; }
          case "show" -> fw.keyboard(true);
          case "hide" -> fw.keyboard(false);
          case "status" -> {}
          default -> { return "error: usage: keyboard soft on|soft off|show|hide|status"; }
        }
        return "software keyboard " + (fw.soft ? "on" : "off") + ", " + (fw.ime ? "showing (" + fw.height / 3 + " px)" : "hidden");
      }
      default -> {
        String result = fw.plugins == null ? null : fw.plugins.command(verb, arg);
        if (result == null && fw.guestPlugins != null) result = fw.guestPlugins.command(verb, arg);
        return result == null ? "error: not supported by the art engine: " + verb : result;
      }
    }
    return "ok";
  }

  static String timezone(Vm vm, String id) {
    if (id.isEmpty()) return TimeZone.getDefault().getID();
    if (!Arrays.asList(TimeZone.getAvailableIDs()).contains(id)) return "error: no time zone " + id;
    applyTimezone(vm, id);
    if (vm.processes != null) vm.processes.deviceChanged("timezone", id, "ok");
    return "ok";
  }

  static void applyTimezone(Vm vm, String id) {
    if (TimeZone.getDefault().getID().equals(id)) return;
    TimeZone.setDefault(TimeZone.getTimeZone(id));
    if (vm.framework.launcher.isShown()) vm.framework.dirty = true;
    Broadcasts.of(vm).registered("android.intent.action.TIMEZONE_CHANGED", Map.of("time-zone", id));
  }

  private static final String WAC = "Lcom/google/android/wearable/compat/WearableActivityController;";

  static String ambient(Vm vm, String arg) {
    Framework fw = vm.framework;
    String trimmed = arg.trim();
    if (trimmed.isEmpty()) {
      boolean on = (int) vm.callStatic(WAC, "ambient", "()Z") != 0;
      return on ? "ambient on" + vm.callStatic(WAC, "displayFlags", "()Ljava/lang/String;") : "ambient off";
    }
    String[] parts = trimmed.split("\\s+");
    boolean on = parts[0].equals("on");
    List<String> flags = parts.length > 1 ? List.of(parts).subList(1, parts.length) : List.of();
    if (!on && (!parts[0].equals("off") || !flags.isEmpty()) || !List.of("burnin", "lowbit").containsAll(flags))
      return "error: usage: ambient [on [burnin] [lowbit]|off]";
    boolean burnIn = flags.contains("burnin"), lowBit = flags.contains("lowbit");
    if (on && (int) vm.callStatic(WAC, "ambient", "()Z") != 0) {
      String currentFlags = String.valueOf(vm.callStatic(WAC, "displayFlags", "()Ljava/lang/String;"));
      String wantedFlags = (burnIn ? " burnin" : "") + (lowBit ? " lowbit" : "");
      if (!currentFlags.equals(wantedFlags))
        return "error: already ambient: ambient off first, a screen is told its display's flags as it enters";
    }
    boolean told = (int) vm.callStatic(WAC, "setAmbient", "(ZZZ)Z", on ? 1 : 0, burnIn ? 1 : 0, lowBit ? 1 : 0) != 0;
    fw.tick();
    return told ? "ok" : "ok (no activity has ambient mode enabled)";
  }

  /** Pixel-by-pixel PNG comparison matching ImageDiff.java (for scripts/snapshot.py). */
  private static String diffImages(String arg) throws IOException {
    String[] parts = arg.trim().split("\\s+");
    if (parts.length < 2 || parts.length > 4) return "error: usage: diff GOLDEN ACTUAL [MAP] [DELTA]";
    Path goldenPath = Standby.path(parts[0]);
    Path actualPath = Standby.path(parts[1]);
    Path mapPath = parts.length >= 3 && !parts[2].matches("[0-9]+") ? Standby.path(parts[2]) : null;
    int delta = 0;
    try {
      if (parts.length == 4) delta = Integer.parseInt(parts[3]);
      else if (parts.length == 3 && mapPath == null) delta = Integer.parseInt(parts[2]);
    } catch (NumberFormatException e) {
      return "error: usage: diff GOLDEN ACTUAL [MAP] [DELTA]";
    }
    BufferedImage g = javax.imageio.ImageIO.read(goldenPath.toFile());
    if (g == null) return "error: cannot read " + parts[0];
    BufferedImage c = javax.imageio.ImageIO.read(actualPath.toFile());
    if (c == null) return "error: cannot read " + parts[1];
    int w = g.getWidth(), h = g.getHeight();
    if (w != c.getWidth() || h != c.getHeight()) {
      return "size " + w + "x" + h + " " + c.getWidth() + "x" + c.getHeight() + " pixels="
          + (long) Math.max(w, c.getWidth()) * Math.max(h, c.getHeight()) + " total=" + (long) w * h + " maxDelta=255";
    }
    int[] gp = g.getRGB(0, 0, w, h, null, 0, w);
    int[] cp = c.getRGB(0, 0, w, h, null, 0, w);
    int[] out = mapPath == null ? null : new int[w * h];
    long over = 0, any = 0;
    int max = 0;
    for (int i = 0; i < gp.length; i++) {
      int a = gp[i], b = cp[i], d = 0;
      if (a != b) {
        for (int shift = 0; shift < 32; shift += 8) d = Math.max(d, Math.abs(((a >>> shift) & 0xff) - ((b >>> shift) & 0xff)));
        any++;
        if (d > delta) over++;
        if (d > max) max = d;
      }
      if (out != null) {
        if (d > delta) out[i] = 0xffff0000;
        else if (d > 0) out[i] = 0xffffc000;
        else {
          int luma = (((a >> 16) & 0xff) * 3 + ((a >> 8) & 0xff) * 6 + (a & 0xff)) / 10;
          int v = 200 + luma * 55 / 255;
          out[i] = 0xff000000 | v << 16 | v << 8 | v;
        }
      }
    }
    if (out != null) {
      BufferedImage m = new BufferedImage(w, h, BufferedImage.TYPE_INT_ARGB);
      m.setRGB(0, 0, w, h, out, 0, w);
      Path parent = mapPath.getParent();
      if (parent != null) Files.createDirectories(parent);
      try (var file = Files.newOutputStream(mapPath); var ios = new javax.imageio.stream.MemoryCacheImageOutputStream(file)) {
        if (!javax.imageio.ImageIO.write(m, "png", ios)) throw new IOException("No PNG writer");
      }
    }
    return "size " + w + "x" + h + " pixels=" + over + " total=" + (long) w * h + " maxDelta=" + max + " changed=" + any;
  }

  /** Changes the device, here and in the app's other processes. */
  static String device(Vm vm, String verb, String arg) {
    String reply = switch (verb) {
      case "sensor" -> SensorControls.command(vm, arg);
      case "thermal" -> Thermal.of(vm).command(arg);
      case "location" -> Locations.command(vm, arg);
      case "network" -> Connectivity.command(vm, arg);
      case "bluetooth" -> Bluetooth.command(vm, arg);
      case "biometrics" -> Biometrics.of(vm).command(arg.trim());
      default -> DisplayControls.command(vm.framework, verb, arg);
    };
    if (vm.processes != null && !reply.startsWith("error:")) vm.processes.deviceChanged(verb, arg, reply);
    return reply;
  }
}
