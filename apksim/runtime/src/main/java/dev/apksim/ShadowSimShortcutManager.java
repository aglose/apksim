package dev.apksim;

import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import java.util.ArrayList;
import java.util.List;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowShortcutManager;

/**
 * Dynamic shortcuts as a launcher has them ({@link Shortcuts}). Robolectric keeps them in a HashMap, so those the app gives
 * no rank came out in any order, and leaves a disabled one published, where a device takes it away.
 */
@Implements(ShortcutManager.class)
public class ShadowSimShortcutManager extends ShadowShortcutManager {
  /** The ids, in the order they were published in. Some may be gone. */
  private static final List<String> published = new ArrayList<>();

  /** A shortcut's place among those of its rank. */
  static synchronized int place(ShortcutInfo s) {
    int i = published.indexOf(s.getId());
    return i < 0 ? published.size() : i;
  }

  private static synchronized void publish(List<ShortcutInfo> list) {
    for (ShortcutInfo s : list) {
      published.remove(s.getId());
      published.add(s.getId());
    }
  }

  @Implementation
  @Override
  protected boolean addDynamicShortcuts(List<ShortcutInfo> list) {
    publish(list);
    return super.addDynamicShortcuts(list);
  }

  @Implementation
  @Override
  protected boolean setDynamicShortcuts(List<ShortcutInfo> list) {
    publish(list);
    return super.setDynamicShortcuts(list);
  }

  @Implementation(minSdk = 30)
  @Override
  protected void pushDynamicShortcut(ShortcutInfo s) {
    publish(List.of(s));
    super.pushDynamicShortcut(s);
  }

  @Implementation
  @Override
  protected void disableShortcuts(List<String> ids) {
    super.disableShortcuts(ids);
    removeDynamicShortcuts(ids);
  }

  @Implementation
  @Override
  protected void disableShortcuts(List<String> ids, CharSequence message) {
    super.disableShortcuts(ids, message);
    removeDynamicShortcuts(ids);
  }
}
