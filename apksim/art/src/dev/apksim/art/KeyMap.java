package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.List;

/** android.view.KeyCharacterMap of the virtual US keyboard, the one keyboard there is. */
final class KeyMap implements Hosts.Attached {
  static final String TYPE = "Landroid/view/KeyCharacterMap;";
  private final Vm vm;
  private final Obj peer;
  KeyMap(Vm vm, Obj peer) { this.vm = vm; this.peer = peer; }
  @Override public Obj peer() { return peer; }

  static KeyMap load(Vm vm, int device) {
    Obj out = vm.allocate(TYPE);
    KeyMap map = new KeyMap(vm, out);
    out.data = map;
    return map;
  }
  int get(int code, int meta) { return Keys.unicode(code, meta); }
  char getNumber(int code) { return Keys.number(code); }
  char getDisplayLabel(int code) { return Keys.label(code); }
  char getMatch(int code, char[] of) { return getMatch(code, of, 0); }
  char getMatch(int code, char[] of, int meta) { return Keys.match(code, of, meta); }
  boolean isPrintingKey(int code) { return getDisplayLabel(code) > ' '; }
  int getKeyboardType() { return 4; } // FULL
  int getModifierBehavior() { return 0; }
  static int getDeadChar(int accent, int c) { return 0; }
  static boolean deviceHasKey(int code) { return code == 3 || code == 4 || code == 24 || code == 25 || code == 26; }
  static Object deviceHasKeys(int[] codes) {
    boolean[] out = new boolean[codes.length];
    for (int i = 0; i < out.length; i++) out[i] = deviceHasKey(codes[i]);
    return out;
  }
  /** The presses that type some text, or null when a character has no key. */
  Object getEvents(char[] text) {
    List<Obj> out = new ArrayList<>();
    for (char c : text) {
      int found = -1, shift = 0;
      for (int s = 0; s < 2 && found < 0; s++) for (int code = 7; code <= 81; code++) if (Keys.character(code, s == 1) == c) { found = code; shift = s; break; }
      if (found < 0) return null;
      if (shift == 1) out.add(Keys.make(vm, 0, 59, 0x41).peer);
      out.add(Keys.make(vm, 0, found, shift * 0x41).peer);
      out.add(Keys.make(vm, 1, found, shift * 0x41).peer);
      if (shift == 1) out.add(Keys.make(vm, 1, 59, 0).peer);
    }
    return Guest.array(vm, Keys.TYPE, out.toArray());
  }
}
