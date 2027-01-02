package dev.apksim;

import android.view.KeyCharacterMap;
import android.view.KeyEvent;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowKeyCharacterMap;

/**
 * Keys pressed with Ctrl or Meta produce no character, as with Android's key maps. Robolectric's returns the
 * plain letter, so Compose took Ctrl+A for typing "a" rather than Select all. The number pad's keys, which Robolectric's
 * map lacks but for the parentheses, are as Android's Virtual.kcm and KeyCharacterMap.cpp have them, in every question an
 * app can ask of the map: Maestro types "+" as NUMPAD_ADD (issue 1129). Caps Lock turns a letter's case
 * around, which Robolectric's map does not know. The other keys keep Robolectric's answers.
 */
@Implements(KeyCharacterMap.class)
public class ShadowDeviceKeyCharacterMap extends ShadowKeyCharacterMap {
  private static final Map<Integer, Character> SYMBOLS = Map.of(
      KeyEvent.KEYCODE_NUMPAD_DIVIDE, '/', KeyEvent.KEYCODE_NUMPAD_MULTIPLY, '*', KeyEvent.KEYCODE_NUMPAD_SUBTRACT, '-',
      KeyEvent.KEYCODE_NUMPAD_ADD, '+', KeyEvent.KEYCODE_NUMPAD_COMMA, ',', KeyEvent.KEYCODE_NUMPAD_EQUALS, '=',
      KeyEvent.KEYCODE_NUMPAD_ENTER, '\n', KeyEvent.KEYCODE_NUMPAD_LEFT_PAREN, '(', KeyEvent.KEYCODE_NUMPAD_RIGHT_PAREN, ')');

  @Implementation
  protected static char nativeGetCharacter(long ptr, int keyCode, int metaState) {
    if ((metaState & (KeyEvent.META_CTRL_MASK | KeyEvent.META_META_MASK)) != 0) return 0;
    char label = numberPad(keyCode);
    if (label == 0) {
      char c = ShadowKeyCharacterMap.nativeGetCharacter(ptr, keyCode, metaState);
      if ((metaState & KeyEvent.META_CAPS_LOCK_ON) == 0 || keyCode < KeyEvent.KEYCODE_A || keyCode > KeyEvent.KEYCODE_Z) return c;
      return Character.isUpperCase(c) ? Character.toLowerCase(c) : Character.toUpperCase(c);
    }
    // No key of the pad types with Alt: Enter has "none" for it, the others nothing, which does not match (matchesMetaState).
    if ((metaState & KeyEvent.META_ALT_MASK) != 0) return 0;
    return needsNumLock(keyCode) && (metaState & KeyEvent.META_NUM_LOCK_ON) == 0 ? 0 : label;
  }

  @Implementation
  protected static char nativeGetDisplayLabel(long ptr, int keyCode) {
    char label = numberPad(keyCode);
    return label != 0 ? label : ShadowKeyCharacterMap.nativeGetDisplayLabel(ptr, keyCode);
  }

  /** The digit, else the symbol of a dial pad or a sum, which "=" and Enter are not (KeyCharacterMap::Parser::finishKey). */
  @Implementation
  protected static char nativeGetNumber(long ptr, int keyCode) {
    char label = numberPad(keyCode);
    if (label == 0) return ShadowKeyCharacterMap.nativeGetNumber(ptr, keyCode);
    return label == '=' || label == '\n' ? 0 : label;
  }

  /** What number and phone fields ask (NumberKeyListener): the key's character if it is one of CHARS, whatever the modifiers. */
  @Implementation
  protected static char nativeGetMatch(long ptr, int keyCode, char[] chars, int metaState) {
    char label = numberPad(keyCode);
    if (label == 0) return ShadowKeyCharacterMap.nativeGetMatch(ptr, keyCode, chars, metaState);
    return new String(chars).indexOf(label) >= 0 ? label : 0;
  }

  /** The label of a key on the number pad, 0 for another key. */
  private static char numberPad(int keyCode) {
    if (keyCode >= KeyEvent.KEYCODE_NUMPAD_0 && keyCode <= KeyEvent.KEYCODE_NUMPAD_9) return (char) ('0' + keyCode - KeyEvent.KEYCODE_NUMPAD_0);
    return keyCode == KeyEvent.KEYCODE_NUMPAD_DOT ? '.' : SYMBOLS.getOrDefault(keyCode, (char) 0);
  }

  /** The digits and the point: without Num Lock they are the arrows, Home, End and the like. */
  private static boolean needsNumLock(int keyCode) {
    return keyCode >= KeyEvent.KEYCODE_NUMPAD_0 && keyCode <= KeyEvent.KEYCODE_NUMPAD_9 || keyCode == KeyEvent.KEYCODE_NUMPAD_DOT;
  }
}
