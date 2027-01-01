package dev.apksim;

import static org.robolectric.util.reflector.Reflector.reflector;

import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/**
 * `--snapshot` (-Dapksim.snapshot=true): the same pixels for the same input, for screenshot tests (docs/snapshots.md).
 * Layer effects, AGSL paint shaders and scaled bitmaps stay on CPU Skia (Metal's float math differs from Skia's in the
 * last bits, and Linux has none), and text carets do not blink: a caret is drawn whenever it would be, whatever the
 * time since the last keystroke. Read once at startup; snapshot launches are cold, so a standby never has it.
 * Headless running instances have steady carets too: their windows have focus, so a focused field's caret would blink,
 * redrawing twice a second, and a Compose caret's blink is work `settle` waits on (Host skips only a View's
 * Editor$Blink, issue 479). That includes headless instances someone does look at (an `apksim serve` tab, `apksim os`,
 * every Linux instance). {@code -Dapksim.caretBlink=true} (`--jvm`) makes a running instance's carets blink as on a
 * device, {@code false} keeps a windowed one's steady; serve tabs and `apksim os` apps are launched by apksim itself,
 * with no way to pass it.
 */
public final class Snapshot {
  private Snapshot() {}

  public static final boolean ON = Boolean.getBoolean("apksim.snapshot");

  /**
   * Compose's caret: the translator passes CursorAnimationState's constructor argument (animate) through here.
   * With it false the caret is shown and stays, as in Compose's own tests (LocalCursorBlinkEnabled). Only where the
   * class keeps its name (debug builds; R8 renames it).
   */
  public static boolean cursorBlink(boolean animate) {
    return animate && !steadyCaret();
  }

  /**
   * Asked when a caret is made, not at startup: a standby builds its shadows before it knows it is headless (and the
   * launcher passes {@code -Dapksim.caretBlink} after the hand-off). Test runs blink, as before.
   */
  static boolean steadyCaret() {
    if (ON) return true;
    if (TestActivities.testRun()) return false;
    String blink = System.getProperty("apksim.caretBlink", "").strip();
    if (blink.equalsIgnoreCase("true")) return false;
    if (blink.equalsIgnoreCase("false")) return true;
    return !SimWindow.displayAvailable();  // unset (or not true/false): steady only without a window
  }

  /**
   * A View's caret (android.widget.Editor) rendered whenever it is visible, not only in the blink's "on" half, and
   * no blink scheduled. Where carets blink (a running instance with a window) the real methods run.
   */
  @Implements(className = "android.widget.Editor", isInAndroidSdk = false)
  public static class ShadowSteadyCaret {
    @RealObject private Object real;
    private EditorReflector editor;  // made once: these run at every draw of a focused field

    private EditorReflector editor() {
      if (editor == null) editor = reflector(EditorReflector.class, real);
      return editor;
    }

    @Implementation
    protected boolean shouldRenderCursor() {
      return steadyCaret() ? editor().isCursorVisible() : editor().shouldRenderCursor();
    }

    /**
     * No blink timer either: Editor.makeBlink only posts its Blink runnable (an invalidate every 500 ms, which would
     * keep `settle` from ever answering) when this is true, and removes it otherwise.
     */
    @Implementation
    protected boolean shouldBlink() {
      return !steadyCaret() && editor().shouldBlink();
    }

    @ForType(className = "android.widget.Editor")
    interface EditorReflector {
      @Direct
      boolean isCursorVisible();

      @Direct
      boolean shouldRenderCursor();

      @Direct
      boolean shouldBlink();
    }
  }
}
