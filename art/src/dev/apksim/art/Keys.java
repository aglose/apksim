package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** android.view.KeyEvent. */
final class Keys implements Hosts.Attached {
  static final String TYPE = "Landroid/view/KeyEvent;";
  final Vm vm;
  final Obj peer;
  int code, action, repeat, meta, flags, source, device = -1, scan;
  int display = -1; // Display.INVALID_DISPLAY until an input target is chosen
  long down, when;
  String characters;
  boolean tracking;

  Keys(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  private static Keys allocate(Vm vm) {
    Obj peer = vm.allocate(TYPE);
    Keys k = new Keys(vm, peer);
    peer.data = k;
    return k;
  }

  static Keys make(Vm vm, int action, int code, int meta) {
    Keys k = allocate(vm);
    k.source = 0x101; // synthesized keyboard input
    k.display = 0;
    k.action = action;
    k.code = code;
    k.meta = meta;
    k.down = k.when = vm.framework.now();
    return k;
  }

  void init(int action, int code) { this.action = action; this.code = code; }
  void init(long down, long when, int action, int code, int repeat) { init(action, code); this.down = down; this.when = when; this.repeat = repeat; }
  void init(long down, long when, int action, int code, int repeat, int meta) { init(down, when, action, code, repeat); this.meta = meta; }
  void init(long down, long when, int action, int code, int repeat, int meta, int device, int scan) { init(down, when, action, code, repeat, meta); this.device = device; this.scan = scan; }
  void init(long down, long when, int action, int code, int repeat, int meta, int device, int scan, int flags) { init(down, when, action, code, repeat, meta, device, scan); this.flags = flags; }
  void init(long down, long when, int action, int code, int repeat, int meta, int device, int scan, int flags, int source) { init(down, when, action, code, repeat, meta, device, scan, flags); this.source = source; }
  void init(long when, String characters, int device, int flags) {
    init(when, when, 2, 0, 0, 0, device, 0, flags, 0x101);
    this.characters = characters;
  }
  void init(Keys o) { init(o, o.when, o.repeat); }
  void init(Keys o, long when, int repeat) {
    init(o.down, when, o.action, o.code, repeat, o.meta, o.device, o.scan, o.flags, o.source);
    display = o.display;
    characters = o.characters;
  }

  static Keys obtain(Vm vm, long down, long when, int action, int code, int repeat, int meta, int device, int scan,
                     int flags, int source, String characters) {
    return obtain(vm, down, when, action, code, repeat, meta, device, scan, flags, source, -1, characters);
  }
  static Keys obtain(Vm vm, long down, long when, int action, int code, int repeat, int meta, int device, int scan,
                     int flags, int source, int display, String characters) {
    Keys k = allocate(vm);
    k.init(down, when, action, code, repeat, meta, device, scan, flags, source);
    k.display = display;
    k.characters = characters;
    return k;
  }
  Keys copy() { return obtain(vm, this); }

  static Keys changeAction(Vm vm, Keys e, int action) { Keys k = obtain(vm, e); k.action = action; k.characters = null; return k; }
  static Keys changeFlags(Vm vm, Keys e, int flags) { Keys k = obtain(vm, e); k.flags = flags; return k; }
  static Keys changeTimeRepeat(Vm vm, Keys e, long when, int repeat) { Keys k = obtain(vm, e); k.when = when; k.repeat = repeat; return k; }
  static Keys obtain(Vm vm, Keys e) { Keys k = allocate(vm); k.init(e); return k; }

  int getAction() { return action; }
  int getKeyCode() { return code; }
  int getRepeatCount() { return repeat; }
  int getMetaState() { return meta; }
  int getModifiers() { return meta & 0x770ff; }
  int getFlags() { return flags; }
  int getSource() { return source; }
  void setSource(int v) { source = v; }
  boolean isFromSource(int v) { return (source & v) == v; }
  int getDeviceId() { return device; }
  Obj getDevice() { return null; }
  int getScanCode() { return scan; }
  int getDisplayId() { return display; }
  void setDisplayId(int v) { display = v; }
  long getDownTime() { return down; }
  long getEventTime() { return when; }
  long getEventTimeNanos() { return java.util.concurrent.TimeUnit.MILLISECONDS.toNanos(when); }
  String getCharacters() { return characters; }
  boolean isShiftPressed() { return (meta & 1) != 0; }
  boolean isAltPressed() { return (meta & 2) != 0; }
  boolean isSymPressed() { return (meta & 4) != 0; }
  boolean isCtrlPressed() { return (meta & 0x1000) != 0; }
  boolean isMetaPressed() { return (meta & 0x10000) != 0; }
  boolean isCapsLockOn() { return (meta & 0x100000) != 0; }
  boolean isNumLockOn() { return (meta & 0x200000) != 0; }
  boolean isFunctionPressed() { return (meta & 8) != 0; }
  boolean hasNoModifiers() { return (meta & 0x770ff) == 0; }
  boolean hasModifiers(int v) { return normalizeMetaState(meta & 0x770ff) == normalizeMetaState(v); }
  boolean isCanceled() { return (flags & 0x20) != 0; }
  boolean isLongPress() { return (flags & 0x80) != 0; }
  boolean isTracking() { return (flags & 0x200) != 0; }
  void startTracking() { tracking = true; }
  boolean isSystem() { return code == 3 || code == 4 || code >= 24 && code <= 26 || code == 82 || code == 84; }
  boolean isPrintingKey() { return character(code, false) != 0; }
  int getUnicodeChar() { return getUnicodeChar(meta); }
  int getUnicodeChar(int meta) { return (meta & 0x1002) != 0 ? 0 : character(code, (meta & 0x100001) != 0); }
  char getNumber() { return code >= 7 && code <= 16 ? (char) ('0' + code - 7) : 0; }
  boolean isScrollLockOn() { return (meta & 0x400000) != 0; }
  char getMatch(char[] of) { return getMatch(of, 0); }
  char getMatch(char[] of, int meta) {
    for (char c : of) if (c == (char) getUnicodeChar(meta) || c == getDisplayLabel() || c == getNumber()) return c;
    return 0;
  }
  static Keys changeTimeRepeat(Vm vm, Keys e, long when, int repeat, int flags) { Keys k = changeTimeRepeat(vm, e, when, repeat); k.flags = flags; return k; }
  @Override public String toString() {
    return "KeyEvent { action=" + (action == 0 ? "ACTION_DOWN" : action == 1 ? "ACTION_UP" : "ACTION_MULTIPLE") + ", keyCode=" + keyCodeToString(code)
        + ", scanCode=" + scan + ", metaState=" + Integer.toHexString(meta) + ", flags=0x" + Integer.toHexString(flags) + ", repeatCount=" + repeat
        + ", eventTime=" + when + ", downTime=" + down + ", deviceId=" + device + ", source=0x" + Integer.toHexString(source) + ", displayId=" + display + " }";
  }
  char getDisplayLabel() { return (char) character(code, true); }
  KeyMap getKeyCharacterMap() { return KeyMap.load(vm, device); }
  /** Tell a KeyEvent.Callback about the press or release. */
  boolean dispatch(Object callback) { return dispatch(callback, null, null); }
  @Hosts.Sig("(Landroid/view/KeyEvent$Callback;Landroid/view/KeyEvent$DispatcherState;Ljava/lang/Object;)")
  boolean dispatch(Object callback, Obj at, Object target) {
    KeyTracking state = at == null ? null : (KeyTracking) at.data;
    if (action == 2) {
      if ((int) vm.call(callback, "onKeyMultiple", "(II" + TYPE + ")Z", code, repeat, peer) != 0) return true;
      if (code == 0) return false;
      action = 0;
      int count = repeat;
      repeat = 0;
      try { return dispatch(callback, null, null); }
      finally { action = 2; repeat = count; }
    }
    if (action == 1) {
      if (state != null) state.handleUpEvent(this);
      return (int) vm.call(callback, "onKeyUp", "(I" + TYPE + ")Z", code, peer) != 0;
    }
    if (action != 0) return false;
    tracking = false;
    boolean used = (int) vm.call(callback, "onKeyDown", "(I" + TYPE + ")Z", code, peer) != 0;
    if (state == null) return used;
    if (used && repeat == 0 && tracking) state.startTracking(this, target);
    else if (isLongPress() && state.isTracking(this)
        && (int) vm.call(callback, "onKeyLongPress", "(I" + TYPE + ")Z", code, peer) != 0) {
      state.performedLongPress(this);
      return true;
    }
    return used;
  }

  static int normalizeMetaState(int v) {
    if ((v & 0xc0) != 0) v |= 1;
    if ((v & 0x30) != 0) v |= 2;
    if ((v & 0x6000) != 0) v |= 0x1000;
    if ((v & 0x60000) != 0) v |= 0x10000;
    return v & 0x7770ff;
  }
  static boolean metaStateHasModifiers(int meta, int v) { return (normalizeMetaState(meta) & 0x770ff) == normalizeMetaState(v); }
  static boolean metaStateHasNoModifiers(int v) { return (normalizeMetaState(v) & 0x770ff) == 0; }
  static boolean isModifierKey(int code) { return code >= 57 && code <= 60 || code == 63 || code >= 113 && code <= 118; }
  static boolean isGamepadButton(int code) { return code >= 96 && code <= 110 || code >= 188 && code <= 203; }
  static boolean isConfirmKey(int code) { return Widget.confirm(code); }
  static boolean isMediaSessionKey(int code) { return code == 79 || code >= 85 && code <= 91 || code == 126 || code == 127 || code == 130; }
  static int getMaxKeyCode() { return 320; }
  static int getDeadChar(int accent, int c) { return 0; }
  static int getMetaStateMask() { return 0x7770ff; }
  static int getModifierMetaStateMask() { return 0x770ff; }
  static String keyCodeToString(int code) {
    return switch (code) {
      case 3 -> "KEYCODE_HOME";
      case 4 -> "KEYCODE_BACK";
      case 19 -> "KEYCODE_DPAD_UP";
      case 20 -> "KEYCODE_DPAD_DOWN";
      case 21 -> "KEYCODE_DPAD_LEFT";
      case 22 -> "KEYCODE_DPAD_RIGHT";
      case 23 -> "KEYCODE_DPAD_CENTER";
      case 61 -> "KEYCODE_TAB";
      case 62 -> "KEYCODE_SPACE";
      case 66 -> "KEYCODE_ENTER";
      case 67 -> "KEYCODE_DEL";
      default -> code >= 7 && code <= 16 ? "KEYCODE_" + (code - 7) : code >= 29 && code <= 54 ? "KEYCODE_" + (char) ('A' + code - 29) : Integer.toString(code);
    };
  }
  static int keyCodeFromString(String s) {
    String name = s.startsWith("KEYCODE_") ? s : "KEYCODE_" + s;
    for (int i = 0; i <= 320; i++) if (keyCodeToString(i).equals(name)) return i;
    try { return Integer.parseInt(s); } catch (NumberFormatException e) { return 0; }
  }

  private static final String PLAIN = "\t \n,.`-=[]\\;'/@+", SHIFT = "\t \n<>~_+{}|:\"?@+";
  private static final int[] CODES = {61, 62, 66, 55, 56, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 81};
  /** The US keyboard's character for a key. */
  static int character(int code, boolean shift) {
    if (code >= 29 && code <= 54) return (shift ? 'A' : 'a') + code - 29;
    if (code >= 7 && code <= 16) return shift ? ")!@#$%^&*(".charAt(code - 7) : '0' + code - 7;
    if (code >= 144 && code <= 153) return '0' + code - 144;
    if (code == 17) return '*';
    if (code == 18) return '#';
    for (int i = 0; i < CODES.length; i++) if (CODES[i] == code) return (shift ? SHIFT : PLAIN).charAt(i);
    return 0;
  }
}
