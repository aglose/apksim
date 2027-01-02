package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;

/** The handle at the side of a long list that drags it from end to end, with the name of the section it passes. */
final class FastScrolls {
  private static final int HIDDEN = 0, SHOWN = 1, DRAGGED = 2;
  private static final int REACH = 96, IDLE = 1500, FADE_IN = 150, FADE_OUT = 300;
  private final Lists.Rows list;
  private final Vm vm;
  private Obj thumb, track;
  private Text label;
  private int thumbLeast, thumbTall, place;
  private boolean inside;
  boolean always;
  private int state = HIDDEN, turn, seen = -1, section = -1;
  private long since = -10_000;
  private float at; // where the handle is, from 0 to 1
  private Object indexer;
  private Object[] sections;
  private Obj indexed;
  private long pending = -1;
  private float pendingY;

  FastScrolls(Lists.Rows list) {
    this.list = list;
    vm = list.vm;
    style(0);
    show(SHOWN);
  }
  void style(int style) {
    Attrs a = style == 0 ? new Attrs(vm, (Obj) list.context, null, A.fastScrollStyle, 0) : new Attrs(vm, (Obj) list.context, null, 0, style);
    thumb = a.drawable(vm.resources.hidden("thumbDrawable"));
    track = a.drawable(vm.resources.hidden("trackDrawable"));
    thumbLeast = a.px(vm.resources.hidden("thumbMinWidth"), 0);
    thumbTall = a.px(vm.resources.hidden("thumbMinHeight"), 0);
    place = a.i(vm.resources.hidden("position"), 0);
    inside = a.i(A.thumbPosition, 0) == 1;
    label = Views.make(vm, "Landroid/widget/TextView;", (Obj) list.context, Text.class);
    label.setSingleLine();
    label.setGravity(17);
    label.setIncludeFontPadding(false);
    int look = a.res(A.textAppearance, 0);
    if (look != 0) label.setTextAppearance(look);
    Obj colors = a.colors(A.textColor);
    if (colors != null) label.setTextColor(colors);
    int size = a.px(A.textSize, 0);
    if (size > 0) label.setTextSize(0, size);
    Obj back = a.drawable(vm.resources.hidden(left() ? "backgroundLeft" : "backgroundRight"));
    int extra = a.px(A.padding, 0);
    label.setBackground(back);
    int[] around = back == null ? null : Drawing.padding(vm, back);
    if (around == null) around = new int[4];
    label.setPadding(around[0] + extra, around[1] + extra, around[2] + extra, around[3] + extra);
    label.setMinimumWidth(a.px(A.minWidth, 0));
    label.setMinimumHeight(a.px(A.minHeight, 0));
    dress();
    list.invalidate();
  }
  private boolean left() { return list.barLeft(list.rtl()); }
  private int wide(Obj d) { return d == null ? 0 : Math.max(0, Drawing.intrinsic(vm, d, true)); }
  private int width() { return Math.max(thumbLeast, wide(thumb)); }
  int room() { return Math.max(width(), wide(track)); }
  private int height() { return Math.max(thumbTall, thumb == null ? 0 : Math.max(0, Drawing.intrinsic(vm, thumb, false))); }

  /** Only a list of four pages or more has a handle, unless the app always wants one. */
  boolean on() { int shown = list.children.size(); return always || shown > 0 && list.count() / shown >= 4; }

  private void show(int next) {
    if (always && next == HIDDEN) next = SHOWN;
    int mine = ++turn;
    if (next == SHOWN) vm.framework.loopers.postMain(() -> { if (mine == turn) show(HIDDEN); }, IDLE);
    if (state == next) return;
    if (state == HIDDEN || next == HIDDEN) since = vm.framework.now();
    state = next;
    dress();
    list.invalidate();
  }

  private void dress() {
    int[] states = state == DRAGGED ? new int[] {0x0101009e, 0x010100a7} : new int[] {0x0101009e}; // enabled, pressed
    if (thumb != null) Drawables.state(vm, thumb, states);
    if (track != null) Drawables.state(vm, track, states);
  }

  void scrolled(int first) {
    if (!on()) return;
    if (state != DRAGGED) at = position();
    if (seen != first) { seen = first; if (state != DRAGGED) show(SHOWN); }
  }

  // ---- where it is ----

  private int top() { return inset() ? list.padTop : 0; }
  private int bottom() { return list.height - (inset() ? list.padBottom : 0); }
  private boolean inset() { return list.getScrollBarStyle() <= 0x01000000; }
  private float from() { return top() + height() / 2f; }
  private float range() { return bottom() - height() / 2f - from(); }
  private float edge() {
    int style = list.getScrollBarStyle(), side = inset() ? left() ? list.padLeft : list.padRight : 0;
    if (style == 0x01000000) side = Math.max(0, side - width());
    return left() ? side : list.width - side - width();
  }
  private float along(float y) { return range() <= 0 ? 0 : Math.max(0, Math.min(1, (y - from()) / range())); }

  private void sections() {
    Obj a = list.inner;
    if (indexed == a) return;
    indexed = a;
    sections = null;
    indexer = null;
    Obj given = a;
    while (given != null && !vm.isInstance(given, "Landroid/widget/SectionIndexer;") && vm.isInstance(given, "Landroid/widget/WrapperListAdapter;"))
      given = (Obj) vm.call(given, "getWrappedAdapter", "()Landroid/widget/ListAdapter;");
    if (given == null || !vm.isInstance(given, "Landroid/widget/SectionIndexer;")) return;
    indexer = given;
    sections = (Object[]) vm.call(given, "getSections", "()[Ljava/lang/Object;");
  }
  void stale() { indexed = null; }
  private int start(int section) { return (int) vm.call(indexer, "getPositionForSection", "(I)I", section); }

  private float position() {
    sections();
    int shown = list.children.size(), all = list.count(), first = list.getFirstVisiblePosition();
    if (shown == 0 || all <= shown) return 0;
    if (sections == null || sections.length == 0) return first / (float) (all - shown);
    int row = first - list.getHeaderViewsCount(), rows = all - list.getHeaderViewsCount();
    if (row < 0) return 0;
    Widget top = (Widget) list.children.get(0), end = (Widget) list.children.get(shown - 1);
    float part = top.height == 0 ? 0 : (list.padTop - top.t) / (float) top.height;
    int section = (int) vm.call(indexer, "getSectionForPosition", "(I)I", row), from = start(section);
    int length = (section < sections.length - 1 ? start(section + 1) : rows) - from;
    float result = (section + (length == 0 ? 0 : (row + part - from) / length)) / sections.length;
    if (row > 0 && row + shown == rows && end.height > 0) { // the last screen covers what is left of the way
      float seen = Math.min(1, (list.height - list.padBottom - end.t) / (float) end.height);
      if (seen > 0) result += (1 - result) * seen;
    }
    return Math.max(0, Math.min(1, result));
  }

  // ---- dragging ----

  private void drag(float y) {
    at = along(y);
    sections();
    int rows = list.count() - list.getHeaderViewsCount() - list.getFooterViewsCount(), row = Math.min(list.count() - 1, (int) (at * list.count()));
    section = -1;
    if (sections != null && sections.length > 1 && rows > 0) {
      int n = sections.length, exact = Math.min(n - 1, (int) (at * n)), before = exact, from = start(exact), next = exact + 1;
      int to = next < n ? start(next) : rows;
      if (to == from) while (before > 0) if (start(--before) != from) { from = start(before); break; } // an empty section belongs to the one before it
      while (next + 1 < n && start(next + 1) == to) next++;
      float low = before / (float) n, high = next / (float) n;
      row = before == exact && at - low < .125f / rows ? from : from + (int) ((to - from) * (at - low) / (high - low));
      row = Math.max(0, Math.min(rows - 1, row));
      section = before;
    }
    list.placeAt(row + list.getHeaderViewsCount());
    list.invalidate();
  }
  private void begin() {
    pending = -1;
    show(DRAGGED);
    list.claim(true);
    list.takenOver();
  }
  private boolean inside(float x, float y) {
    float l = edge(), r = l + width(), more = Math.max(0, REACH - width());
    if (left() ? x < l || x > r + more : x < l - more || x > r) return false;
    if (track != null) return true;
    float middle = from() + at * range(), half = Math.max(REACH, height()) / 2f;
    return y >= middle - half && y <= middle + half;
  }
  boolean intercepts(Motion e) {
    if (!on()) return false;
    switch (e.masked()) {
      case 0 -> {
        if (!inside(e.x(), e.y())) return false;
        if (!list.inScroller()) return true;
        pending = vm.framework.now() + 100;
        pendingY = e.y();
      }
      case 2 -> {
        if (!inside(e.x(), e.y())) pending = -1;
        else if (pending >= 0 && pending <= vm.framework.now()) { begin(); return touched(e); }
      }
      case 1, 3 -> pending = -1;
      default -> {}
    }
    return false;
  }
  boolean touched(Motion e) {
    if (!on() && state != DRAGGED) return false;
    switch (e.masked()) {
      case 0 -> { if (inside(e.x(), e.y()) && !list.inScroller()) { begin(); return true; } }
      case 2 -> {
        if (pending >= 0 && Math.abs(e.y() - pendingY) > 16) begin();
        if (state == DRAGGED) { drag(e.y()); return true; }
      }
      case 1 -> {
        if (pending >= 0) { begin(); drag(e.y()); }
        if (state == DRAGGED) { list.claim(false); show(SHOWN); section = -1; return true; }
      }
      case 3 -> { pending = -1; if (state == DRAGGED) { list.claim(false); show(SHOWN); section = -1; return true; } }
      default -> {}
    }
    return false;
  }

  // ---- drawing ----

  void draw(GuestCanvas c) {
    if (!on() || c.dry) return;
    float way = Math.min(1, (vm.framework.now() - since) / (float) (state == HIDDEN ? FADE_OUT : FADE_IN)), alpha = state == HIDDEN ? 1 - way : way;
    if (way < 1) list.postInvalidateOnAnimation();
    if (alpha <= 0) return;
    float slide = state == HIDDEN ? (left() ? -way : way) * room() : 0;
    int x = Math.round(edge() + slide), w = width(), h = height();
    if (track != null) {
      int thick = wide(track), l = x + (w - thick) / 2, gap = inside ? 0 : h / 2;
      vm.call(track, "setAlpha", "(I)V", Math.round(255 * alpha));
      Drawing.bounds(vm, track, l, top() + gap, l + thick, bottom() - gap);
      Drawing.draw(vm, track, c);
    }
    float middle = from() + at * range();
    if (thumb != null) {
      vm.call(thumb, "setAlpha", "(I)V", Math.round(255 * alpha));
      int t = Math.round(middle - h / 2f);
      Drawing.bounds(vm, thumb, x, t, x + w, t + h);
      Drawing.draw(vm, thumb, c);
    }
    if (state != DRAGGED || section < 0 || sections[section] == null || sections[section].toString().isEmpty()) return;
    String name = sections[section].toString();
    if (!name.equals(label.getText().toString())) label.setText(name);
    int most = place == 0 ? list.width : left() ? list.width - x - w : x;
    label.measure(Math.max(0, most) | Integer.MIN_VALUE, 0);
    int wide = Math.min(most, label.measuredWidth), tall = label.measuredHeight;
    label.layout(0, 0, wide, tall);
    float half = tall / 2f, where = place == 0 ? top() + (bottom() - top()) / 10f + half : place == 1 ? middle : middle - half;
    where = Math.max(top() + half, Math.min(bottom() - half, where));
    int l = place == 0 ? (list.width - wide) / 2 : left() ? x + w : x - wide;
    int count = c.save();
    c.concat(AffineTransform.getTranslateInstance(l, where - half));
    label.vDraw(c.peer);
    while (c.saveCount() > count) c.restore();
  }
}
