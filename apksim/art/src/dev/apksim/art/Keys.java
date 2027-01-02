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
  boolean isPrintingKey() { return getDisplayLabel() > ' '; }
  int getUnicodeChar() { return getUnicodeChar(meta); }
  int getUnicodeChar(int meta) { return unicode(code, meta); }
  char getNumber() { return number(code); }
  boolean isScrollLockOn() { return (meta & 0x400000) != 0; }
  char getMatch(char[] of) { return getMatch(of, 0); }
  char getMatch(char[] of, int meta) { return match(code, of, meta); }
  static Keys changeTimeRepeat(Vm vm, Keys e, long when, int repeat, int flags) { Keys k = changeTimeRepeat(vm, e, when, repeat); k.flags = flags; return k; }
  @Override public String toString() {
    return "KeyEvent { action=" + (action == 0 ? "ACTION_DOWN" : action == 1 ? "ACTION_UP" : "ACTION_MULTIPLE") + ", keyCode=" + keyCodeToString(code)
        + ", scanCode=" + scan + ", metaState=" + Integer.toHexString(meta) + ", flags=0x" + Integer.toHexString(flags) + ", repeatCount=" + repeat
        + ", eventTime=" + when + ", downTime=" + down + ", deviceId=" + device + ", source=0x" + Integer.toHexString(source) + ", displayId=" + display + " }";
  }
  char getDisplayLabel() { return label(code); }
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
  static int getMaxKeyCode() { return NAMES.length - 1; }
  static int getDeadChar(int accent, int c) { return 0; }
  static int getMetaStateMask() { return 0x7770ff; }
  static int getModifierMetaStateMask() { return 0x770ff; }
  // Android 17 KeyEvent.KEYCODE_* in code order. The control and adb commands use these names too.
  private static final String[] NAMES = {
      /*   0 */ "UNKNOWN", "SOFT_LEFT", "SOFT_RIGHT", "HOME", "BACK", "CALL", "ENDCALL", "0",
      /*   8 */ "1", "2", "3", "4", "5", "6", "7", "8",
      /*  16 */ "9", "STAR", "POUND", "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT", "DPAD_CENTER",
      /*  24 */ "VOLUME_UP", "VOLUME_DOWN", "POWER", "CAMERA", "CLEAR", "A", "B", "C",
      /*  32 */ "D", "E", "F", "G", "H", "I", "J", "K",
      /*  40 */ "L", "M", "N", "O", "P", "Q", "R", "S",
      /*  48 */ "T", "U", "V", "W", "X", "Y", "Z", "COMMA",
      /*  56 */ "PERIOD", "ALT_LEFT", "ALT_RIGHT", "SHIFT_LEFT", "SHIFT_RIGHT", "TAB", "SPACE", "SYM",
      /*  64 */ "EXPLORER", "ENVELOPE", "ENTER", "DEL", "GRAVE", "MINUS", "EQUALS", "LEFT_BRACKET",
      /*  72 */ "RIGHT_BRACKET", "BACKSLASH", "SEMICOLON", "APOSTROPHE", "SLASH", "AT", "NUM", "HEADSETHOOK",
      /*  80 */ "FOCUS", "PLUS", "MENU", "NOTIFICATION", "SEARCH", "MEDIA_PLAY_PAUSE", "MEDIA_STOP", "MEDIA_NEXT",
      /*  88 */ "MEDIA_PREVIOUS", "MEDIA_REWIND", "MEDIA_FAST_FORWARD", "MUTE", "PAGE_UP", "PAGE_DOWN", "PICTSYMBOLS", "SWITCH_CHARSET",
      /*  96 */ "BUTTON_A", "BUTTON_B", "BUTTON_C", "BUTTON_X", "BUTTON_Y", "BUTTON_Z", "BUTTON_L1", "BUTTON_R1",
      /* 104 */ "BUTTON_L2", "BUTTON_R2", "BUTTON_THUMBL", "BUTTON_THUMBR", "BUTTON_START", "BUTTON_SELECT", "BUTTON_MODE", "ESCAPE",
      /* 112 */ "FORWARD_DEL", "CTRL_LEFT", "CTRL_RIGHT", "CAPS_LOCK", "SCROLL_LOCK", "META_LEFT", "META_RIGHT", "FUNCTION",
      /* 120 */ "SYSRQ", "BREAK", "MOVE_HOME", "MOVE_END", "INSERT", "FORWARD", "MEDIA_PLAY", "MEDIA_PAUSE",
      /* 128 */ "MEDIA_CLOSE", "MEDIA_EJECT", "MEDIA_RECORD", "F1", "F2", "F3", "F4", "F5",
      /* 136 */ "F6", "F7", "F8", "F9", "F10", "F11", "F12", "NUM_LOCK",
      /* 144 */ "NUMPAD_0", "NUMPAD_1", "NUMPAD_2", "NUMPAD_3", "NUMPAD_4", "NUMPAD_5", "NUMPAD_6", "NUMPAD_7",
      /* 152 */ "NUMPAD_8", "NUMPAD_9", "NUMPAD_DIVIDE", "NUMPAD_MULTIPLY", "NUMPAD_SUBTRACT", "NUMPAD_ADD", "NUMPAD_DOT", "NUMPAD_COMMA",
      /* 160 */ "NUMPAD_ENTER", "NUMPAD_EQUALS", "NUMPAD_LEFT_PAREN", "NUMPAD_RIGHT_PAREN", "VOLUME_MUTE", "INFO", "CHANNEL_UP", "CHANNEL_DOWN",
      /* 168 */ "ZOOM_IN", "ZOOM_OUT", "TV", "WINDOW", "GUIDE", "DVR", "BOOKMARK", "CAPTIONS",
      /* 176 */ "SETTINGS", "TV_POWER", "TV_INPUT", "STB_POWER", "STB_INPUT", "AVR_POWER", "AVR_INPUT", "PROG_RED",
      /* 184 */ "PROG_GREEN", "PROG_YELLOW", "PROG_BLUE", "APP_SWITCH", "BUTTON_1", "BUTTON_2", "BUTTON_3", "BUTTON_4",
      /* 192 */ "BUTTON_5", "BUTTON_6", "BUTTON_7", "BUTTON_8", "BUTTON_9", "BUTTON_10", "BUTTON_11", "BUTTON_12",
      /* 200 */ "BUTTON_13", "BUTTON_14", "BUTTON_15", "BUTTON_16", "LANGUAGE_SWITCH", "MANNER_MODE", "3D_MODE", "CONTACTS",
      /* 208 */ "CALENDAR", "MUSIC", "CALCULATOR", "ZENKAKU_HANKAKU", "EISU", "MUHENKAN", "HENKAN", "KATAKANA_HIRAGANA",
      /* 216 */ "YEN", "RO", "KANA", "ASSIST", "BRIGHTNESS_DOWN", "BRIGHTNESS_UP", "MEDIA_AUDIO_TRACK", "SLEEP",
      /* 224 */ "WAKEUP", "PAIRING", "MEDIA_TOP_MENU", "11", "12", "LAST_CHANNEL", "TV_DATA_SERVICE", "VOICE_ASSIST",
      /* 232 */ "TV_RADIO_SERVICE", "TV_TELETEXT", "TV_NUMBER_ENTRY", "TV_TERRESTRIAL_ANALOG", "TV_TERRESTRIAL_DIGITAL", "TV_SATELLITE", "TV_SATELLITE_BS", "TV_SATELLITE_CS",
      /* 240 */ "TV_SATELLITE_SERVICE", "TV_NETWORK", "TV_ANTENNA_CABLE", "TV_INPUT_HDMI_1", "TV_INPUT_HDMI_2", "TV_INPUT_HDMI_3", "TV_INPUT_HDMI_4", "TV_INPUT_COMPOSITE_1",
      /* 248 */ "TV_INPUT_COMPOSITE_2", "TV_INPUT_COMPONENT_1", "TV_INPUT_COMPONENT_2", "TV_INPUT_VGA_1", "TV_AUDIO_DESCRIPTION", "TV_AUDIO_DESCRIPTION_MIX_UP", "TV_AUDIO_DESCRIPTION_MIX_DOWN", "TV_ZOOM_MODE",
      /* 256 */ "TV_CONTENTS_MENU", "TV_MEDIA_CONTEXT_MENU", "TV_TIMER_PROGRAMMING", "HELP", "NAVIGATE_PREVIOUS", "NAVIGATE_NEXT", "NAVIGATE_IN", "NAVIGATE_OUT",
      /* 264 */ "STEM_PRIMARY", "STEM_1", "STEM_2", "STEM_3", "DPAD_UP_LEFT", "DPAD_DOWN_LEFT", "DPAD_UP_RIGHT", "DPAD_DOWN_RIGHT",
      /* 272 */ "MEDIA_SKIP_FORWARD", "MEDIA_SKIP_BACKWARD", "MEDIA_STEP_FORWARD", "MEDIA_STEP_BACKWARD", "SOFT_SLEEP", "CUT", "COPY", "PASTE",
      /* 280 */ "SYSTEM_NAVIGATION_UP", "SYSTEM_NAVIGATION_DOWN", "SYSTEM_NAVIGATION_LEFT", "SYSTEM_NAVIGATION_RIGHT", "ALL_APPS", "REFRESH", "THUMBS_UP", "THUMBS_DOWN",
      /* 288 */ "PROFILE_SWITCH", "VIDEO_APP_1", "VIDEO_APP_2", "VIDEO_APP_3", "VIDEO_APP_4", "VIDEO_APP_5", "VIDEO_APP_6", "VIDEO_APP_7",
      /* 296 */ "VIDEO_APP_8", "FEATURED_APP_1", "FEATURED_APP_2", "FEATURED_APP_3", "FEATURED_APP_4", "DEMO_APP_1", "DEMO_APP_2", "DEMO_APP_3",
      /* 304 */ "DEMO_APP_4", "KEYBOARD_BACKLIGHT_DOWN", "KEYBOARD_BACKLIGHT_UP", "KEYBOARD_BACKLIGHT_TOGGLE", "STYLUS_BUTTON_PRIMARY", "STYLUS_BUTTON_SECONDARY", "STYLUS_BUTTON_TERTIARY", "STYLUS_BUTTON_TAIL",
      /* 312 */ "RECENT_APPS", "MACRO_1", "MACRO_2", "MACRO_3", "MACRO_4", "EMOJI_PICKER", "SCREENSHOT", "DICTATE",
      /* 320 */ "NEW", "CLOSE", "DO_NOT_DISTURB", "PRINT", "LOCK", "FULLSCREEN", "F13", "F14",
      /* 328 */ "F15", "F16", "F17", "F18", "F19", "F20", "F21", "F22",
      /* 336 */ "F23", "F24", "ACCESSIBILITY", "CONTEXTUAL_SEARCH", "CONTEXTUAL_INSERT"
  };
  static String keyCodeToString(int code) {
    return code >= 0 && code < NAMES.length ? "KEYCODE_" + NAMES[code] : Integer.toString(code);
  }
  static int keyCodeFromString(String s) {
    try {
      int code = Integer.parseInt(s);
      return code >= 0 && code < NAMES.length ? code : 0;
    } catch (NumberFormatException ignored) {}
    String name = s.startsWith("KEYCODE_") ? s.substring(8) : s;
    for (int i = 0; i < NAMES.length; i++) if (NAMES[i].equals(name)) return i;
    return 0;
  }

  // KeyEvent and KeyCharacterMap ask the same virtual keyboard. Num Lock gates the digits and
  // decimal point when typing, but a number field can match their labels with either lock state.
  static int unicode(int code, int meta) {
    meta = normalizeMetaState(meta);
    if ((meta & (2 | 0x1000 | 0x10000)) != 0) return 0; // Alt, Ctrl or Meta
    if ((code >= 144 && code <= 153 || code == 158) && (meta & 0x200000) == 0) return 0;
    boolean shift = (meta & 1) != 0;
    if (code >= 29 && code <= 54 && (meta & 0x100000) != 0) shift = !shift;
    return character(code, shift);
  }
  static char label(int code) { return (char) character(code, code >= 29 && code <= 54); }
  static char number(int code) {
    return code >= 7 && code <= 16 || code >= 144 && code <= 163 && code != 160 && code != 161 ? label(code) : 0;
  }
  static char match(int code, char[] of, int meta) {
    int typed = unicode(code, meta);
    for (char c : of) if (c != 0 && c == typed) return c;
    int plain = character(code, false), shifted = character(code, true);
    for (char c : of) if (c != 0 && (c == plain || c == shifted)) return c;
    return 0;
  }

  private static final String PLAIN = "\t \n,.`-=[]\\;'/@+", SHIFT = "\t \n<>~_+{}|:\"?@+";
  private static final int[] CODES = {61, 62, 66, 55, 56, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 81};
  /** The US keyboard's character for a key. */
  static int character(int code, boolean shift) {
    if (code >= 29 && code <= 54) return (shift ? 'A' : 'a') + code - 29;
    if (code >= 7 && code <= 16) return shift ? ")!@#$%^&*(".charAt(code - 7) : '0' + code - 7;
    if (code >= 144 && code <= 163) return "0123456789/*-+.,\n=()".charAt(code - 144);
    if (code == 17) return '*';
    if (code == 18) return '#';
    for (int i = 0; i < CODES.length; i++) if (CODES[i] == code) return (shift ? SHIFT : PLAIN).charAt(i);
    return 0;
  }
}
