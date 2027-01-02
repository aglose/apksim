package dev.apksim;

import android.view.KeyEvent;
import java.lang.reflect.Field;
import java.util.HashMap;
import java.util.Map;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowKeyEvent;

/**
 * The names of key codes. Robolectric has the native that reads a name but not the one that writes it, so
 * {@link KeyEvent#keyCodeToString} answered "30" for KEYCODE_B, in apps too (issue 1129). A code without a name still
 * answers its number, as on a device.
 */
@Implements(KeyEvent.class)
public class ShadowSimKeyEvent extends ShadowKeyEvent {
  /** Built at the first name asked for: apps start without it. */
  private static final class Names {
    static final Map<Integer, String> BY_CODE = new HashMap<>();

    static {
      for (Field f : KeyEvent.class.getFields()) {
        if (f.getType() != int.class || !f.getName().startsWith("KEYCODE_")) continue;
        try {
          BY_CODE.put(f.getInt(null), f.getName().substring("KEYCODE_".length()));
        } catch (IllegalAccessException e) {
          throw new AssertionError(e);
        }
      }
    }
  }

  @Implementation
  protected static String nativeKeyCodeToString(int keyCode) {
    return Names.BY_CODE.get(keyCode);
  }
}
