package dev.apksim;

import android.view.View;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityManager;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.accessibility.AccessibilityNodeProvider;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.WeakHashMap;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ShadowAccessibilityManager;

/**
 * Views that say what they show only while accessibility is on. A Flutter app is one such view: its engine has Dart
 * build the semantics tree, which costs it work on every frame, only from the moment AccessibilityManager is enabled, so
 * `nodes` saw one empty view. The first command that reads the screen while such a view is on it ({@link #reads}: `nodes`,
 * `tap-text`, `ui`, `wait until`...) turns accessibility on, as `uiautomator` does on a device by connecting, waits for the
 * view's first tree and then answers. On without a service or touch exploration, so the app does not take it for a screen
 * reader's user. It stays on until the process ends.
 *
 * <p>Nothing else turns it on: not a launch, nor what only watches (the flight recorder, a failure bundle, `settle`), which
 * would change what it watches. An app without such a view (the framework's, Compose's) is never told. Any class that
 * overrides getAccessibilityNodeProvider counts: a chart drawn on a canvas that answers null turns accessibility on too.
 */
final class LateTrees {
  private LateTrees() {}

  /** How long a query waits for a view's first tree. One that has none by then (a game's canvas) is not waited for again, nor is another of its class. */
  private static final long FIRST_TREE_NANOS = 3_000_000_000L;
  private static final WeakHashMap<View, Long> ASKED = new WeakHashMap<>();
  /** Classes of which a view had no tree by then, and none has had one since. */
  private static final Set<Class<?>> TREELESS = new HashSet<>();
  /** Views that have had a tree: one of these without one says nothing of its class. */
  private static final Set<View> SEEN = java.util.Collections.newSetFromMap(new WeakHashMap<>());
  private static final Set<Class<?>> THREW = new HashSet<>();
  private static boolean on;

  /** Whether a query turned accessibility on: `screenreader off` leaves it so. */
  static boolean on() {
    return on;
  }

  /** Whether a control command answers from the accessibility tree. */
  static boolean reads(String[] a) {
    return switch (a[0]) {
      case "nodes", "tap-text", "ui-tree", "wait-tree", "wait", "a11y" -> true;
      case "ui" -> a.length > 1 && a[1].matches("tree|at|find|node");
      case "autofill" -> a.length > 1 && a[1].equals("fill");
      default -> false;
    };
  }

  /**
   * Whether a query has to wait: a shown view's first tree is on its way. Turns accessibility on when a view withholds its
   * tree for want of it. Main thread; asked again every loop turn until false.
   */
  static boolean waking(List<View> roots) {
    if (TestActivities.testRun()) return false;  // a test has UiAutomation
    boolean waiting = false;
    for (View root : roots) waiting |= waking(root);
    return waiting;
  }

  private static boolean waking(View v) {
    if (v.getVisibility() != View.VISIBLE) return false;
    boolean waiting = v.getWidth() > 0 && v.getHeight() > 0 && OWN_PROVIDER.get(v.getClass()) && first(v);
    if (v instanceof ViewGroup g) {
      for (int i = 0; i < g.getChildCount(); i++) waiting |= waking(g.getChildAt(i));
    }
    return waiting;
  }

  /** Whether the view's first tree is still to come. Not of one that throws (or a listener of the app's that hears of accessibility): this runs in Host's loop. */
  private static boolean first(View v) {
    try {
      return awaited(v);
    } catch (RuntimeException | LinkageError e) {
      if (THREW.add(v.getClass())) {
        System.err.println("[apksim] " + v.getClass().getName() + " is not waited for, asked for what it shows it threw:");
        e.printStackTrace();
      }
      return false;
    }
  }

  private static boolean awaited(View v) {
    AccessibilityNodeProvider p = v.getAccessibilityNodeProvider();
    if (p == null) {
      AccessibilityManager am = RuntimeEnvironment.getApplication().getSystemService(AccessibilityManager.class);
      if (am.isEnabled()) return false;  // it has none even so
      on = true;
      System.err.println("[apksim] accessibility is on from here: " + v.getClass().getName() + " says what it shows only then");
      Shadow.<ShadowAccessibilityManager>extract(am).setEnabled(true);  // tells the app's listeners
      p = v.getAccessibilityNodeProvider();
      if (p == null) return false;
    }
    AccessibilityNodeInfo host = p.createAccessibilityNodeInfo(AccessibilityNodeProvider.HOST_VIEW_ID);
    if (host != null && host.getChildCount() > 0) {
      SEEN.add(v);
      TREELESS.remove(v.getClass());
      return false;
    }
    if (TREELESS.contains(v.getClass())) return false;
    long now = System.nanoTime();
    if (now - ASKED.computeIfAbsent(v, k -> now) < FIRST_TREE_NANOS) return true;
    if (!SEEN.contains(v)) TREELESS.add(v.getClass());
    return false;
  }

  /**
   * Whether the app's own class (or a library's in the APK) answers getAccessibilityNodeProvider: what a view that draws
   * its own widgets overrides, by a name R8 leaves alone. Compose's sets a delegate instead, and has its tree at all times.
   */
  static boolean drawsItsOwn(View v) {
    return OWN_PROVIDER.get(v.getClass());
  }

  private static final ClassValue<Boolean> OWN_PROVIDER = new ClassValue<>() {
    @Override
    protected Boolean computeValue(Class<?> type) {
      try {
        return !type.getMethod("getAccessibilityNodeProvider").getDeclaringClass().getName().startsWith("android.");
      } catch (NoSuchMethodException | LinkageError e) {
        return false;  // a class of the app's whose methods name a class it lacks
      }
    }
  };
}
