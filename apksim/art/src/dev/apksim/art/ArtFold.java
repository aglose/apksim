package dev.apksim.art;

import dev.apksim.DeviceProfile;
import java.util.Locale;

/**
 * Folding device state per VM: the four folding presets, posture ({@code --fold open|half|closed}, {@code fold}),
 * hinge angle, cover vs inner display sizing, and Jetpack WindowManager extensions.
 */
final class ArtFold {
  static final String EXTENSIONS = "Landroidx/window/extensions/ArtFoldExtensions;";

  enum Hinge { BOOK, CLAMSHELL, TRIFOLD }
  enum State { OPEN, HALF, CLOSED }

  record Spec(String device, Hinge hinge, int innerW, int innerH, float innerDensity, float innerInches,
      int coverW, int coverH, float coverDensity, float coverInches, float panelMm, float openHeightMm) {
    DeviceProfile display(State s) {
      boolean closed = s == State.CLOSED;
      float density = closed ? coverDensity : innerDensity;
      int wDp = Math.round((closed ? coverW : innerW) / density);
      int hDp = Math.round((closed ? coverH : innerH) / density);
      return new DeviceProfile(device, "foldable", wDp, hDp, density, (int) (wDp * density), (int) (hDp * density));
    }

    float[] hinges() {
      return hinge == Hinge.TRIFOLD ? new float[] {1 / 3f, 2 / 3f} : new float[] {0.5f};
    }
  }

  private static final Spec[] SPECS = {
    new Spec("pixel-10-pro-fold", Hinge.BOOK, 2076, 2152, 390 / 160f, 8.0f, 1080, 2364, 390 / 160f, 6.4f, 5.2f, 155.2f),
    new Spec("galaxy-z-fold7", Hinge.BOOK, 1968, 2184, 420 / 160f, 8.0f, 1080, 2520, 420 / 160f, 6.5f, 4.2f, 158.4f),
    new Spec("galaxy-z-flip7", Hinge.CLAMSHELL, 1080, 2520, 420 / 160f, 6.9f, 948, 1048, 420 / 160f, 4.1f, 6.5f, 166.7f),
    new Spec("galaxy-z-trifold", Hinge.TRIFOLD, 2160, 1584, 320 / 160f, 10.0f, 1080, 2520, 420 / 160f, 6.5f, 3.9f, 159.2f),
  };

  private volatile State state = State.OPEN;
  private volatile Float angle;
  private volatile boolean extensionsUsed;

  private ArtFold() {}

  static ArtFold of(Vm vm) { return vm.state(ArtFold.class, v -> new ArtFold()); }

  static Spec spec(String name) {
    if (name == null) return null;
    for (Spec s : SPECS) if (s.device.equals(name)) return s;
    return null;
  }

  static Spec spec(DeviceProfile profile) {
    return profile == null ? null : spec(profile.name());
  }

  static String names() {
    StringBuilder sb = new StringBuilder();
    for (Spec s : SPECS) sb.append(sb.length() > 0 ? ", " : "").append(s.device);
    return sb.toString();
  }

  static State parse(String s) {
    if (s == null) return null;
    return switch (s) {
      case "open", "flat" -> State.OPEN;
      case "half", "half-open", "half-opened" -> State.HALF;
      case "closed", "close", "folded" -> State.CLOSED;
      default -> null;
    };
  }

  static State parseLaunch(String s) {
    if (s == null) return State.OPEN;
    return switch (s) {
      case "open" -> State.OPEN;
      case "half" -> State.HALF;
      case "closed" -> State.CLOSED;
      default -> throw new IllegalArgumentException("--fold takes open, half or closed");
    };
  }

  static State stateAt(float degrees) {
    return degrees < 30 ? State.CLOSED : degrees < 150 ? State.HALF : State.OPEN;
  }

  void initial(State s) {
    state = s == null ? State.OPEN : s;
    angle = null;
  }

  State state() { return state; }

  boolean closed() { return state == State.CLOSED; }

  boolean halfOpened() { return state == State.HALF; }

  float angle() {
    Float a = angle;
    if (a != null) return a;
    return switch (state) {
      case OPEN -> 180f;
      case HALF -> 90f;
      case CLOSED -> 0f;
    };
  }

  DeviceProfile profileFor(String name) {
    Spec s = spec(name);
    return s == null ? null : s.display(state);
  }

  int[][] bounds(DeviceProfile profile, int w, int h) {
    Spec s = spec(profile);
    if (s == null || state == State.CLOSED) return null;
    boolean turned = w != h && (w > h) != (s.innerW > s.innerH);
    boolean vertical = (s.hinge == Hinge.CLAMSHELL) == turned;
    float[] at = s.hinges();
    int[][] out = new int[at.length][];
    for (int i = 0; i < at.length; i++) {
      if (vertical) {
        int x = Math.round(w * at[i]);
        out[i] = new int[] {x, 0, x, h};
      } else {
        int y = Math.round(h * at[i]);
        out[i] = new int[] {0, y, w, y};
      }
    }
    return out;
  }

  void notifyExtensions(Vm vm) {
    if (extensionsUsed) vm.callStatic(EXTENSIONS, "notifyChanged", "()V");
  }

  Object nativeCall(Vm vm, String key, Object[] a) {
    extensionsUsed = true;
    return switch (key) {
      case "vendorApiLevel()I" -> Boolean.parseBoolean(System.getProperty("apksim.windowExtensions", "true")) ? 2 : 0;
      case "halfOpened()Z" -> halfOpened() ? 1 : 0;
      case "bounds(II)[I" -> {
        int[][] b = bounds(vm.framework.profile, (int) a[0], (int) a[1]);
        if (b == null) yield null;
        int[] flat = new int[b.length * 4];
        for (int i = 0; i < b.length; i++) System.arraycopy(b[i], 0, flat, i * 4, 4);
        yield flat;
      }
      default -> throw new UnsupportedOperationException(EXTENSIONS + "." + key);
    };
  }

  private static Object[] target(String[] a, State was) {
    if (a[1].equals("toggle")) return new Object[] {was == State.CLOSED ? State.OPEN : State.CLOSED, null};
    if (a[1].equals("angle")) {
      if (a.length < 3) return null;
      float deg;
      try { deg = Float.parseFloat(a[2]); }
      catch (NumberFormatException e) { return null; }
      if (!(deg >= 0 && deg <= 180)) return null;
      return new Object[] {stateAt(deg), deg};
    }
    State to = parse(a[1]);
    return to == null ? null : new Object[] {to, null};
  }

  String command(Vm vm, String arg) {
    Framework fw = vm.framework;
    Spec s = spec(fw.profile);
    if (s == null) return "error: " + fw.profile.name() + " does not fold (--device " + names() + ")";
    String trimmed = arg.trim();
    if (trimmed.isEmpty()) {
      return vm.instrumentation != null ? state.name().toLowerCase(Locale.ROOT) : describe(fw);
    }
    String[] parts = ("fold " + trimmed).split("\\s+");
    State was = state;
    Object[] t = target(parts, was);
    if (t == null) {
      return vm.instrumentation != null ? "error: usage: fold [open|half|angle DEGREES]"
          : "error: usage: fold [open|half|closed|toggle|angle DEGREES]";
    }
    State to = (State) t[0];
    Float deg = (Float) t[1];
    boolean reshape = (to == State.CLOSED) != (was == State.CLOSED);
    if (reshape && vm.instrumentation != null) {
      return "error: a test run keeps its display: launch with --fold " + (to == State.CLOSED ? "closed" : "open");
    }
    state = to;
    angle = deg;
    if (reshape) {
      DeviceProfile next = s.display(to);
      fw.profile = next;
      int w = next.widthPx(), h = next.heightPx();
      if ((fw.rotation & 1) == 1) { int tmp = w; w = h; h = tmp; }
      fw.width = w;
      fw.height = h;
      fw.dpi = Math.round(next.density() * 160);
      int mask = Configs.of(vm).refresh();
      for (Win win : fw.windows.shown()) {
        win.insetsDirty = true;
        win.requestLayout();
      }
      fw.configurationChanged(mask);
    }
    SensorControls.hingeChanged(vm);
    notifyExtensions(vm);
    fw.tick();
    return "ok";
  }

  String describe(Framework fw) {
    Spec s = spec(fw.profile);
    if (s == null) return fw.profile.name() + " does not fold (device " + names() + ")";
    int[][] b = bounds(fw.profile, fw.width, fw.height);
    String posture = switch (state) {
      case OPEN -> "open";
      case HALF -> "half";
      case CLOSED -> "closed";
    };
    float deg = angle();
    String degText = deg == Math.rint(deg) ? String.valueOf((int) deg) : String.valueOf(deg);
    StringBuilder sb = new StringBuilder(posture).append(", hinge ").append(degText)
        .append(" (").append(fw.profile.name()).append(' ')
        .append(fw.profile.widthDp()).append('x').append(fw.profile.heightDp()).append(" dp")
        .append(fw.profile.density() == 2f ? "" : " @" + fw.profile.density())
        .append(", ").append(fw.width).append('x').append(fw.height).append(" px");
    if (b == null) sb.append(", cover display");
    else {
      sb.append(b.length == 1 ? ", fold " : ", folds ");
      for (int i = 0; i < b.length; i++) {
        if (i > 0) sb.append(' ');
        sb.append(b[i][0] == b[i][2] ? "x=" + b[i][0] : "y=" + b[i][1]);
      }
    }
    return sb.append(')').toString();
  }
}
