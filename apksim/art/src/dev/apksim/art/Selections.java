package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.Rectangle;
import java.util.List;

/**
 * The drops under a text's cursor and at both ends of its selection. They lie over the windows and take their touches
 * first: a drag moves the cursor or that end, a tap on the cursor's drop opens and closes the bar of text actions.
 */
final class Selections {
  private static final int CURSOR = 0, START = 1, END = 2, GONE_AFTER = 4000, TOUCH = 80, RECENT = 15_000;
  private final Framework fw;
  private Text text; // whose cursor has its drop
  private int at, size, turn;
  private Text held;
  private int which;
  private float grabX, grabY, downX, downY, lastX, wordDelta;
  private boolean moved;
  private Magnifiers glass;
  private long copied = -RECENT;
  Selections(Framework fw) { this.fw = fw; }

  /** A tap put the cursor of a text somewhere: its drop shows for a while, and right after a copy so does the bar with Paste. */
  void tapped(Text t) {
    text = null;
    if (!t.caret() || t.length() == 0 || t.getSelectionStart() < 0) return;
    show(t);
    if (fw.now() - copied < RECENT) {
      int mine = turn;
      fw.loopers.postMain(() -> { if (turn == mine && text == t && alive()) ActionModes.text(t); }, 301);
    }
  }
  void copied() { copied = fw.now(); }
  void hide() { text = null; }

  private void show(Text t) {
    text = t;
    at = t.getSelectionStart();
    size = t.length();
    int mine = ++turn;
    fw.loopers.postMain(() -> { if (turn == mine && held == null) { text = null; fw.invalidate(); } }, GONE_AFTER);
    fw.invalidate();
  }
  /** Typing, or a move of the cursor by anything else, takes the drop away. */
  private boolean alive() {
    if (text == null) return false;
    if (!text.attached || !text.caret() || text.getSelectionStart() != at || text.getSelectionEnd() != at || text.length() != size) text = null;
    return text != null;
  }

  /** The place of a drop on the screen, or null when its spot is scrolled out of sight. */
  private Rectangle place(Text t, int kind) {
    int offset = kind == END ? Math.max(t.getSelectionStart(), t.getSelectionEnd()) : Math.min(t.getSelectionStart(), t.getSelectionEnd());
    Win win = t.attachedWin();
    if (win == null || offset < 0 || offset > t.length()) return null;
    int[] in = new int[2];
    t.getLocationInWindow(in);
    float[] spot = t.spot(offset);
    int x = in[0] + Math.round(spot[0]), y = in[1] + Math.round(spot[1]);
    Rectangle seen = Magnifiers.visible(t, in);
    seen.grow(2, 2);
    if (!seen.contains(x, y)) return null;
    Obj drop = drop(t, kind);
    if (drop == null) return null;
    int w = Drawing.intrinsic(fw.vm, drop, true), h = Drawing.intrinsic(fw.vm, drop, false);
    int hot = kind == CURSOR ? w / 2 : (kind == START) != t.rtl() ? w * 3 / 4 : w / 4;
    return new Rectangle(win.x + x - hot, win.y + y, w, h);
  }
  private static Obj drop(Text t, int kind) { return kind == CURSOR ? t.getTextSelectHandle() : (kind == START) != t.rtl() ? t.getTextSelectHandleLeft() : t.getTextSelectHandleRight(); }

  private Text selected() {
    for (Win w : fw.windows.shown()) {
      Text t = w.mode == null ? null : w.mode.selection();
      if (t != null && t.hasSelection() && t.attachedWin() == w) return t;
    }
    return null;
  }

  void draw(GuestCanvas c) {
    if (alive()) draw(c, text, CURSOR);
    Text t = selected();
    if (t != null) { draw(c, t, START); draw(c, t, END); }
  }
  private void draw(GuestCanvas c, Text t, int kind) {
    Rectangle r = place(t, kind);
    if (r == null) return;
    Obj drop = drop(t, kind);
    Drawing.bounds(fw.vm, drop, r.x, r.y, r.x + r.width, r.y + r.height);
    Drawing.draw(fw.vm, drop, c);
  }

  /** Whether a pointer event in screen coordinates belongs to a drop. */
  boolean touch(int action, float x, float y) {
    if (action == 0) {
      Text t = selected();
      held = null;
      if (t != null) { if (!grab(t, END, x, y)) grab(t, START, x, y); }
      else if (alive()) grab(text, CURSOR, x, y);
      return held != null;
    }
    if (held == null) return false;
    if (action == 2 && held.attached) {
      if (!moved && Math.hypot(x - downX, y - downY) < 8) return true;
      moved = true;
      ActionModes.hold(held);
      move(x - grabX, y - grabY);
    }
    if (action == 1 || action == 3) {
      Text t = held;
      held = null;
      if (glass != null) { glass.dismiss(); glass = null; }
      if (which == CURSOR) {
        if (t.attached) show(t);
        if (action == 1 && !moved && t.attached) ActionModes.toggle(t);
      }
      if (moved) ActionModes.moved(t);
      fw.invalidate();
    }
    return true;
  }
  private boolean grab(Text t, int kind, float x, float y) {
    Rectangle r = place(t, kind);
    if (r == null) return false;
    Rectangle touch = new Rectangle(r);
    touch.grow(Math.max(0, (TOUCH - r.width) / 2), Math.max(0, (TOUCH - r.height) / 2));
    touch.translate(0, Math.max(0, r.y - touch.y)); // it hangs below the line, whose text stays touchable
    if (!touch.contains(x, y)) return false;
    // A window over the text, the bar of actions among them, is touched before the drop.
    List<Win> shown = fw.windows.shown();
    for (int i = shown.size() - 1; i >= 0 && shown.get(i) != t.attachedWin(); i--) if ((shown.get(i).params.flags & 16) == 0 && shown.get(i).contains(x, y)) return false;
    held = t;
    which = kind;
    int hot = kind == CURSOR ? r.width / 2 : (kind == START) != t.rtl() ? r.width * 3 / 4 : r.width / 4;
    grabX = x - r.x - hot;
    grabY = y - r.y;
    downX = x;
    downY = y;
    lastX = Float.NaN;
    wordDelta = 0;
    moved = false;
    return true;
  }

  private void move(float x, float y) {
    Text t = held;
    int[] on = new int[2];
    t.getLocationOnScreen(on);
    x -= on[0];
    y -= on[1];
    int now = which == END ? t.getSelectionEnd() : t.getSelectionStart();
    y -= t.lineHeightAt(now) / 2f; // a drop hangs from the bottom of its line
    int to = t.at(x, y);
    if (which == CURSOR) { t.chars().select(to, to); at = to; }
    else {
      int other = which == START ? t.getSelectionEnd() : t.getSelectionStart();
      boolean start = which == START, right = !Float.isNaN(lastX) && x > lastX, left = !Float.isNaN(lastX) && x < lastX;
      boolean grows = start ? to < now && !right : to > now && !left;
      if (grows) { // a selection grows by words, once the finger is half way through one
        int[] word = t.word(to);
        int middle = (word[0] + word[1] + (start ? 1 : 0)) / 2;
        int next = start ? to <= middle ? word[0] : now : to >= middle ? word[1] : now;
        wordDelta = next == to || next == now ? wordDelta : x - t.spot(next)[0];
        to = next;
      } else { // and shrinks by characters
        to = t.at(x - wordDelta, y);
        if (start ? to < now : to > now) to = now;
      }
      if (start ? to >= other : to <= other) to = start ? Math.max(0, other - 1) : Math.min(t.length(), other + 1);
      if (start) t.chars().select(to, other); else t.chars().select(other, to);
    }
    lastX = x;
    t.bringPointIntoView(to);
    if (glass == null) { glass = new Magnifiers(fw.vm, null); glass.init(t); }
    float[] spot = t.spot(to);
    glass.show(x, spot[1] - t.lineHeightAt(to) / 2f);
    fw.invalidate();
  }
}
