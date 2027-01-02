package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** The platform's basic layouts. */
final class Box {
  private Box() {}

  static class Frame extends Group {
    boolean measureAll;
    int foregroundPad;
    Frame(Vm vm, Obj peer) { super(vm, peer); }
    @Override void styled(Attrs a) { super.styled(a); measureAll = a.b(A.measureAllChildren, false); foregroundGravity = a.i(A.foregroundGravity, 119); }
    void setMeasureAllChildren(boolean v) { measureAll = v; }
    boolean getMeasureAllChildren() { return measureAll; }
    boolean getConsiderGoneChildrenWhenMeasuring() { return measureAll; }
    @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.Frame; }
    @Override Lp.Frame make() { return Lp.make(vm, "Landroid/widget/FrameLayout$LayoutParams;", Lp.Frame.class); }
    @Override Lp generateDefaultLayoutParams() { Lp lp = make(); lp.width = lp.height = Lp.MATCH; return lp; }
    @Override Lp copy(Lp src) { Lp.Frame lp = make(); if (src instanceof Lp.Frame f) lp.init(f); else lp.convert(src); return lp; }
    @Override boolean shouldDelayChildPressedState() { return false; }

    @Override void onMeasure(int ws, int hs) {
      boolean loose = mode(ws) != EXACTLY || mode(hs) != EXACTLY;
      List<Widget> match = new ArrayList<>();
      int mw = 0, mh = 0, state = 0;
      for (Widget c : widgets()) {
        if (c.visibility == GONE && !measureAll) continue;
        vMeasureChildWithMargins(c, ws, 0, hs, 0);
        Lp.Margin lp = (Lp.Margin) c.lp;
        mw = Math.max(mw, c.measuredWidth + lp.leftMargin + lp.rightMargin);
        mh = Math.max(mh, c.measuredHeight + lp.topMargin + lp.bottomMargin);
        state |= c.getMeasuredState();
        if (loose && (lp.width == Lp.MATCH || lp.height == Lp.MATCH)) match.add(c);
      }
      mw = Math.max(mw + padLeft + padRight, suggestedWidth());
      mh = Math.max(mh + padTop + padBottom, suggestedHeight());
      if (foregroundDrawable != null) {
        mw = Math.max(mw, Drawing.minimum(vm, foregroundDrawable, true));
        mh = Math.max(mh, Drawing.minimum(vm, foregroundDrawable, false));
      }
      setMeasuredDimension(resolveSizeAndState(mw, ws, state), resolveSizeAndState(mh, hs, state << 16));
      if (match.size() > 1) for (Widget c : match) {
        Lp.Margin lp = (Lp.Margin) c.lp;
        int cw = lp.width == Lp.MATCH ? spec(Math.max(0, measuredWidth - padLeft - padRight - lp.leftMargin - lp.rightMargin), EXACTLY)
            : getChildMeasureSpec(ws, padLeft + padRight + lp.leftMargin + lp.rightMargin, lp.width);
        int ch = lp.height == Lp.MATCH ? spec(Math.max(0, measuredHeight - padTop - padBottom - lp.topMargin - lp.bottomMargin), EXACTLY)
            : getChildMeasureSpec(hs, padTop + padBottom + lp.topMargin + lp.bottomMargin, lp.height);
        c.vMeasureTo(cw, ch);
      }
    }
    @Override void onLayout(boolean changed, int l, int t, int r, int b) {
      int right = r - l - padRight, bottom = b - t - padBottom;
      for (Widget c : widgets()) {
        if (c.visibility == GONE) continue;
        Lp.Margin lp = (Lp.Margin) c.lp;
        int gravity = Gravity.absolute(lp instanceof Lp.Frame f && f.gravity != -1 ? f.gravity : 0x800033, rtl());
        int w = c.measuredWidth, h = c.measuredHeight;
        int x = switch (gravity & 7) {
          case 1 -> padLeft + (right - padLeft - w) / 2 + lp.leftMargin - lp.rightMargin;
          case 5 -> right - w - lp.rightMargin;
          default -> padLeft + lp.leftMargin;
        };
        int y = switch (gravity & 0x70) {
          case 0x10 -> padTop + (bottom - padTop - h) / 2 + lp.topMargin - lp.bottomMargin;
          case 0x50 -> bottom - h - lp.bottomMargin;
          default -> padTop + lp.topMargin;
        };
        c.vLayoutTo(x, y, x + w, y + h);
      }
    }
    @Override Object getAccessibilityClassName() { return "android.widget.FrameLayout"; }
  }

  static class Linear extends Group {
    boolean baselineAligned = true, largest;
    int orientation, baselineChild = -1, baselineTop, showDividers, dividerPadding;
    float weightSum = -1;
    Obj divider;
    private int total;
    Linear(Vm vm, Obj peer) { super(vm, peer); gravity = 0x800033; }
    @Override void styled(Attrs a) {
      super.styled(a);
      setOrientation(a.i(A.orientation, orientation));
      int g = a.i(A.gravity, -1);
      if (g >= 0) setGravity(g);
      baselineAligned = a.b(A.baselineAligned, true);
      weightSum = a.f(A.weightSum, -1);
      baselineChild = a.i(A.baselineAlignedChildIndex, -1);
      largest = a.b(A.measureWithLargestChild, false);
      setDividerDrawable(a.drawable(A.divider));
      showDividers = a.i(A.showDividers, 0);
      dividerPadding = a.px(A.dividerPadding, 0);
    }
    int getOrientation() { return orientation; }
    void setOrientation(int v) { if (orientation != v) { orientation = v; vRequestLayout(); } }
    int getGravity() { return gravity; }
    void setGravity(int g) {
      if ((g & 0x800007) == 0) g |= 0x800003;
      if ((g & 0x70) == 0) g |= 0x30;
      if (gravity != g) { gravity = g; vRequestLayout(); }
    }
    void setHorizontalGravity(int g) { gravity = gravity & ~0x800007 | g & 0x800007; vRequestLayout(); }
    void setVerticalGravity(int g) { gravity = gravity & ~0x70 | g & 0x70; vRequestLayout(); }
    boolean isBaselineAligned() { return baselineAligned; }
    void setBaselineAligned(boolean v) { baselineAligned = v; }
    int getBaselineAlignedChildIndex() { return baselineChild; }
    void setBaselineAlignedChildIndex(int v) { baselineChild = v; }
    boolean isMeasureWithLargestChildEnabled() { return largest; }
    void setMeasureWithLargestChildEnabled(boolean v) { largest = v; }
    float getWeightSum() { return weightSum; }
    void setWeightSum(float v) { weightSum = Math.max(0, v); }
    int getShowDividers() { return showDividers; }
    void setShowDividers(int v) { if (v != showDividers) { showDividers = v; vRequestLayout(); setWillNotDraw(divider == null || v == 0); } }
    Obj getDividerDrawable() { return divider; }
    void setDividerDrawable(Obj d) {
      if (d == divider) return;
      divider = d;
      dw = d == null ? 0 : Math.max(0, Drawing.intrinsic(vm, d, true));
      dh = d == null ? 0 : Math.max(0, Drawing.intrinsic(vm, d, false));
      if (d != null) setWillNotDraw(false);
      vRequestLayout();
    }
    void setDividerPadding(int v) { dividerPadding = v; }
    int getDividerPadding() { return dividerPadding; }
    int getDividerWidth() { return dw; }
    private int dw, dh;
    @Override boolean shouldDelayChildPressedState() { return false; }
    @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.Linear; }
    @Override Lp.Linear make() { return Lp.make(vm, "Landroid/widget/LinearLayout$LayoutParams;", Lp.Linear.class); }
    @Override Lp generateDefaultLayoutParams() { Lp lp = make(); lp.width = orientation == 0 ? Lp.WRAP : Lp.MATCH; lp.height = Lp.WRAP; return lp; }
    @Override Lp copy(Lp src) { Lp.Linear lp = make(); if (src instanceof Lp.Linear f) lp.init(f); else lp.convert(src); return lp; }

    private boolean dividerBefore(int index) {
      if (divider == null) return false;
      if (index == children.size()) return (showDividers & 4) != 0;
      boolean seen = false;
      for (int i = index - 1; i >= 0; i--) if (children.get(i).visibility != GONE) { seen = true; break; }
      return seen ? (showDividers & 2) != 0 : (showDividers & 1) != 0;
    }

    @Override void onMeasure(int ws, int hs) { measure(ws, hs, orientation == 1); }
    // What a TableRow does otherwise: the empty columns before a child, and the measuring of a child.
    int skipped(int index) { return 0; }
    void cell(Widget c, int index, int ws, int usedWidth, int hs, int usedHeight) { vMeasureChildWithMargins(c, ws, usedWidth, hs, usedHeight); }
    private static int before(Lp lp) { return lp instanceof Lp.Row r ? r.before : 0; }
    private static int after(Lp lp) { return lp instanceof Lp.Row r ? r.after : 0; }

    // main is the axis children follow each other on.
    final void measure(int ws, int hs, boolean down) {
      total = baselineTop = 0;
      int cross = 0, crossMatch = 0, crossWeighted = 0, state = 0, biggest = Integer.MIN_VALUE, used = 0;
      int mainSpec = down ? hs : ws, crossSpec = down ? ws : hs, mainMode = mode(mainSpec), crossMode = mode(crossSpec);
      float weights = 0;
      boolean allMatch = true, matchCross = false, skipped = false;
      boolean align = !down && baselineAligned;
      int[] ascent = {-1, -1, -1, -1}, descent = {-1, -1, -1, -1}; // by vertical gravity
      int gap = down ? dh : dw;
      int start = down ? padTop : padLeft, end = down ? padBottom : padRight, side = down ? padLeft + padRight : padTop + padBottom;
      List<Widget> all = widgets();
      for (int i = 0; i < all.size(); i++) {
        Widget c = all.get(i);
        total += skipped(i);
        if (c.visibility == GONE) continue;
        if (dividerBefore(children.indexOf(c))) total += gap;
        Lp.Linear lp = (Lp.Linear) c.lp;
        weights += lp.weight;
        int mm = down ? lp.topMargin + lp.bottomMargin : lp.leftMargin + lp.rightMargin, cm = down ? lp.leftMargin + lp.rightMargin : lp.topMargin + lp.bottomMargin;
        int main = down ? lp.height : lp.width, across = down ? lp.width : lp.height;
        boolean excess = main == 0 && lp.weight > 0;
        if (mainMode == EXACTLY && excess) {
          total = Math.max(total, total + mm);
          if (align) c.vMeasureTo(spec(size(ws), 0), spec(size(hs), 0)); // for its baseline
          else skipped = true;
        } else {
          if (excess) { if (down) lp.height = Lp.WRAP; else lp.width = Lp.WRAP; }
          int taken = weights == 0 ? total : 0;
          if (down) cell(c, i, ws, 0, hs, taken); else cell(c, i, ws, taken, hs, 0);
          int size = down ? c.measuredHeight : c.measuredWidth;
          if (excess) { if (down) lp.height = 0; else lp.width = 0; used += size; }
          total = Math.max(total, total + size + mm + after(lp));
          if (children.indexOf(c) == baselineChild - 1) baselineTop = total; // as the phone counts it: without the padding
          if (largest) biggest = Math.max(size, biggest);
        }
        boolean stretch = crossMode != EXACTLY && across == Lp.MATCH;
        matchCross |= stretch;
        int csize = (down ? c.measuredWidth : c.measuredHeight) + cm;
        state |= c.getMeasuredState();
        if (align) {
          baseline(c, lp, csize, ascent, descent);
        }
        cross = Math.max(cross, csize);
        allMatch &= across == Lp.MATCH;
        if (lp.weight > 0) crossWeighted = Math.max(crossWeighted, stretch ? cm : csize);
        else crossMatch = Math.max(crossMatch, stretch ? cm : csize);
      }
      if (total > 0 && dividerBefore(children.size())) total += gap;
      cross = Math.max(cross, most(ascent) + most(descent));
      if (largest && mainMode != EXACTLY) {
        total = 0;
        for (Widget c : all) if (c.visibility != GONE) {
          Lp.Linear lp = (Lp.Linear) c.lp;
          total += biggest + (down ? lp.topMargin + lp.bottomMargin : lp.leftMargin + lp.rightMargin);
        }
      }
      total += start + end;
      int size = Math.max(total, down ? suggestedHeight() : suggestedWidth());
      int resolved = resolveSizeAndState(size, mainSpec, 0);
      size = resolved & 0xffffff;
      int left = size - total + (since(24) ? used : 0);
      if (skipped || (since(28) || left != 0) && weights > 0) {
        float remaining = weightSum > 0 ? weightSum : weights;
        total = 0;
        if (align) { Arrays.fill(ascent, -1); Arrays.fill(descent, -1); cross = -1; }
        for (Widget c : all) {
          if (c.visibility == GONE) continue;
          if (dividerBefore(children.indexOf(c))) total += gap;
          Lp.Linear lp = (Lp.Linear) c.lp;
          int mm = down ? lp.topMargin + lp.bottomMargin : lp.leftMargin + lp.rightMargin, cm = down ? lp.leftMargin + lp.rightMargin : lp.topMargin + lp.bottomMargin;
          int main = down ? lp.height : lp.width, across = down ? lp.width : lp.height;
          if (lp.weight > 0) {
            int share = (int) (lp.weight * left / remaining);
            left -= share;
            remaining -= lp.weight;
            int now = down ? c.measuredHeight : c.measuredWidth;
            int want = largest && mainMode != EXACTLY ? biggest : main == 0 ? share : now + share;
            if (main == 0 && !since(24) && mainMode != EXACTLY) want = now + share;
            int ms = spec(Math.max(0, want), EXACTLY), cs = getChildMeasureSpec(crossSpec, side + cm, across);
            c.vMeasureTo(down ? cs : ms, down ? ms : cs);
            state |= down ? c.getMeasuredState() & 0xff00 : c.getMeasuredState() & 0xff000000;
          }
          int csize = (down ? c.measuredWidth : c.measuredHeight) + cm;
          cross = Math.max(cross, csize);
          boolean stretch = crossMode != EXACTLY && across == Lp.MATCH;
          crossMatch = Math.max(crossMatch, stretch ? cm : csize);
          allMatch &= across == Lp.MATCH;
          total = Math.max(total, total + (down ? c.measuredHeight : c.measuredWidth) + mm + after(lp));
          if (align) {
            baseline(c, lp, csize, ascent, descent);
          }
        }
        if (dividerBefore(children.size())) total += gap;
        total += start + end;
        cross = Math.max(cross, most(ascent) + most(descent));
      } else {
        crossMatch = Math.max(crossMatch, crossWeighted);
        if (largest && mainMode != EXACTLY) for (Widget c : all) if (c.visibility != GONE && ((Lp.Linear) c.lp).weight > 0) {
          int ms = spec(biggest, EXACTLY);
          c.vMeasureTo(down ? spec(c.measuredWidth, EXACTLY) : ms, down ? ms : spec(c.measuredHeight, EXACTLY));
        }
      }
      if (!allMatch && crossMode != EXACTLY) cross = crossMatch;
      cross = Math.max(cross + side, down ? suggestedWidth() : suggestedHeight());
      high = ascent[1];
      low = descent[2];
      if (down) setMeasuredDimension(resolveSizeAndState(cross, ws, state), resolved);
      else setMeasuredDimension(resolved | state & 0xff000000, resolveSizeAndState(cross, hs, state << 16));
      if (matchCross) for (Widget c : all) {
        Lp.Linear lp = (Lp.Linear) c.lp;
        if (c.visibility == GONE || (down ? lp.width : lp.height) != Lp.MATCH) continue;
        if (down) {
          int old = lp.height;
          lp.height = c.measuredHeight;
          vMeasureChildWithMargins(c, spec(measuredWidth, EXACTLY), 0, hs, 0);
          lp.height = old;
        } else {
          int old = lp.width;
          lp.width = c.measuredWidth;
          vMeasureChildWithMargins(c, ws, 0, spec(measuredHeight, EXACTLY), 0);
          lp.width = old;
        }
      }
    }
    /** The highest top above a baseline shared at the top, and the deepest bottom below one shared at the bottom. */
    private int high = -1, low = -1;
    private void baseline(Widget c, Lp.Linear lp, int size, int[] ascent, int[] descent) {
      int base = c.vBaseline();
      if (base == -1) return;
      int kind = ((lp.gravity < 0 ? gravity : lp.gravity) & 0x70) >> 4 >> 1; // centre or none, top, bottom, fill
      ascent[kind] = Math.max(ascent[kind], base);
      descent[kind] = Math.max(descent[kind], size - base);
    }
    private static int most(int[] v) { return Math.max(Math.max(v[0], v[1]), Math.max(v[2], v[3])); }
    private boolean since(int sdk) { return vm.framework.targetSdk() >= sdk; }

    @Override void onLayout(boolean changed, int l, int t, int r, int b) {
      boolean down = orientation == 1, rtl = rtl();
      int g = Gravity.absolute(gravity, rtl), at;
      List<Widget> all = widgets();
      if (down) {
        at = switch (gravity & 0x70) { case 0x50 -> padTop + b - t - total; case 0x10 -> padTop + (b - t - total) / 2; default -> padTop; };
        int right = r - l - padRight, room = r - l - padLeft - padRight;
        for (Widget c : all) {
          if (c.visibility == GONE) continue;
          Lp.Linear lp = (Lp.Linear) c.lp;
          int own = Gravity.absolute(lp.gravity < 0 ? gravity & 0x800007 : lp.gravity, rtl) & 7;
          int x = own == 1 ? padLeft + (room - c.measuredWidth) / 2 + lp.leftMargin - lp.rightMargin
              : own == 5 ? right - c.measuredWidth - lp.rightMargin : padLeft + lp.leftMargin;
          if (dividerBefore(children.indexOf(c))) at += dh;
          at += lp.topMargin;
          c.vLayoutTo(x, at, x + c.measuredWidth, at + c.measuredHeight);
          at += c.measuredHeight + lp.bottomMargin;
        }
        return;
      }
      at = switch (g & 7) { case 5 -> padLeft + r - l - total; case 1 -> padLeft + (r - l - total) / 2; default -> padLeft; };
      int bottom = b - t - padBottom, room = b - t - padTop - padBottom;
      for (int i = 0; i < all.size(); i++) {
        int index = rtl ? all.size() - 1 - i : i;
        Widget c = all.get(index);
        if (!rtl) at += skipped(index);
        if (c.visibility == GONE) { if (rtl) at += skipped(index); continue; }
        Lp.Linear lp = (Lp.Linear) c.lp;
        int base = baselineAligned && lp.height != Lp.MATCH ? c.vBaseline() : -1;
        int own = (lp.gravity < 0 ? gravity : lp.gravity) & 0x70;
        int y = switch (own) {
          case 0x10 -> padTop + (room - c.measuredHeight) / 2 + lp.topMargin - lp.bottomMargin;
          case 0x50 -> bottom - c.measuredHeight - lp.bottomMargin - (base != -1 ? low - (c.measuredHeight - base) : 0);
          case 0x30 -> padTop + lp.topMargin + (base != -1 ? high - base : 0);
          default -> padTop;
        };
        if (dividerBefore(children.indexOf(c))) at += dw;
        at += lp.leftMargin;
        int x = at + before(lp);
        c.vLayoutTo(x, y, x + c.measuredWidth, y + c.measuredHeight);
        at += c.measuredWidth + lp.rightMargin + after(lp);
        if (rtl) at += skipped(index);
      }
    }
    @Override int getBaseline() {
      if (baselineChild < 0) return super.getBaseline();
      if (baselineChild >= children.size()) throw new Vm.Thrown(new RuntimeException("mBaselineAlignedChildIndex of LinearLayout set to an index that is out of bounds."));
      Widget c = (Widget) children.get(baselineChild);
      int base = c.vBaseline();
      if (base == -1) return baselineChild == 0 ? -1 : fail();
      int top = orientation == 1 ? baselineTop : 0, spare = b - t - total; // known once measured: a RelativeLayout asks before the layout
      if (orientation == 1 && (gravity & 0x70) == 0x50) top = spare - padBottom;
      if (orientation == 1 && (gravity & 0x70) == 0x10) top += (spare - padTop - padBottom) / 2;
      return top + ((Lp.Linear) c.lp).topMargin + base;
    }
    private static int fail() { throw new Vm.Thrown(new RuntimeException("mBaselineAlignedChildIndex of LinearLayout points to a View that doesn't know how to get its baseline.")); }
    @Override void onDraw(Obj canvas) {
      if (divider == null) return;
      GuestCanvas c = (GuestCanvas) canvas.data;
      List<Widget> all = widgets();
      Widget last = null;
      for (Widget w : all) {
        if (w.visibility == GONE) continue;
        last = w;
        if (!dividerBefore(children.indexOf(w))) continue;
        Lp.Linear lp = (Lp.Linear) w.lp;
        if (orientation == 1) line(c, w.t - lp.topMargin - dh, true);
        else line(c, rtl() ? w.r + lp.rightMargin : w.l - lp.leftMargin - dw, false);
      }
      if (dividerBefore(children.size()) && last != null) {
        Lp.Linear lp = (Lp.Linear) last.lp;
        if (orientation == 1) line(c, last.b + lp.bottomMargin, true);
        else line(c, rtl() ? last.l - lp.leftMargin - dw : last.r + lp.rightMargin, false);
      }
    }
    private void line(GuestCanvas c, int at, boolean down) {
      if (down) Drawing.bounds(vm, divider, padLeft + dividerPadding, at, width - padRight - dividerPadding, at + dh);
      else Drawing.bounds(vm, divider, at, padTop + dividerPadding, at + dw, height - padBottom - dividerPadding);
      Drawing.draw(vm, divider, c);
    }
    @Override Object getAccessibilityClassName() { return "android.widget.LinearLayout"; }
  }

  static final class Relative extends Group {
    private static final int NONE = Integer.MIN_VALUE;
    int ignore;
    private Widget baselineView;
    Relative(Vm vm, Obj peer) { super(vm, peer); gravity = 0x800033; }
    @Override void styled(Attrs a) { super.styled(a); ignore = a.res(A.ignoreGravity, -1); setGravity(a.i(A.gravity, gravity)); }
    void setGravity(int g) {
      if ((g & 0x800007) == 0) g |= 0x800003;
      if ((g & 0x70) == 0) g |= 0x30;
      gravity = g;
      vRequestLayout();
    }
    int getGravity() { return gravity; }
    void setIgnoreGravity(int id) { ignore = id; }
    int getIgnoreGravity() { return ignore; }
    void setHorizontalGravity(int g) { gravity = gravity & ~0x800007 | g & 0x800007; vRequestLayout(); }
    void setVerticalGravity(int g) { gravity = gravity & ~0x70 | g & 0x70; vRequestLayout(); }
    @Override boolean shouldDelayChildPressedState() { return false; }
    @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.Relative; }
    @Override Lp.Relative make() { return Lp.make(vm, "Landroid/widget/RelativeLayout$LayoutParams;", Lp.Relative.class); }
    @Override Lp copy(Lp src) { Lp.Relative lp = make(); if (src instanceof Lp.Relative f) lp.init(f); else lp.convert(src); return lp; }
    @Override int getBaseline() { return baselineView != null ? baselineView.vBaseline() : super.getBaseline(); }

    private List<Widget> sorted(int[] verbs, Map<Widget, int[]> rules) {
      List<Widget> out = new ArrayList<>(), open = new ArrayList<>(widgets());
      while (!open.isEmpty()) {
        int before = open.size();
        for (var it = open.iterator(); it.hasNext(); ) {
          Widget c = it.next();
          boolean ready = true;
          for (int verb : verbs) {
            int id = rules.get(c)[verb];
            if (id > 0) for (Widget o : open) if (o != c && o.id == id) ready = false;
          }
          if (ready) { out.add(c); it.remove(); break; }
        }
        if (open.size() == before) throw new Vm.Thrown(new IllegalStateException("Circular dependencies cannot exist in RelativeLayout"));
      }
      return out;
    }
    private Widget related(int id, int verb, Map<Widget, int[]> rules) {
      for (int n = 0; id > 0 && n <= children.size(); n++) {
        Widget v = null;
        for (Widget c : widgets()) if (c.id == id) v = c;
        if (v == null) return null;
        if (v.visibility != GONE) return v;
        id = rules.get(v)[verb]; // a gone anchor stands for its own anchor
      }
      return null;
    }

    @Override void onMeasure(int ws, int hs) {
      boolean rtl = rtl();
      Map<Widget, int[]> rules = new HashMap<>();
      for (Widget c : widgets()) rules.put(c, ((Lp.Relative) c.lp).sides(rtl));
      int myW = mode(ws) == 0 ? -1 : size(ws), myH = mode(hs) == 0 ? -1 : size(hs);
      int width = mode(ws) == EXACTLY ? myW : 0, height = mode(hs) == EXACTLY ? myH : 0;
      boolean wrapW = mode(ws) != EXACTLY, wrapH = mode(hs) != EXACTLY, offH = false, offV = false;
      int[] across = {0, 1, 5, 7, 16, 17, 18, 19}, downwards = {2, 3, 4, 6, 8};
      List<Widget> hs1 = sorted(across, rules), vs = sorted(downwards, rules);
      for (Widget c : hs1) {
        if (c.visibility == GONE) continue;
        Lp.Relative lp = (Lp.Relative) c.lp;
        int[] r = rules.get(c);
        horizontal(c, lp, r, rules, myW);
        int w = childSpec(lp.l, lp.r, lp.width, lp.leftMargin, lp.rightMargin, padLeft, padRight, myW);
        int room = myH < 0 ? 0 : Math.max(0, myH - padTop - padBottom - lp.topMargin - lp.bottomMargin);
        int h = myH < 0 ? lp.height >= 0 ? spec(lp.height, EXACTLY) : 0 : spec(room, lp.width == Lp.MATCH ? EXACTLY : AT_MOST);
        c.vMeasureTo(w, h);
        offH |= positionH(c, lp, r, myW, wrapW);
      }
      for (Widget c : vs) {
        if (c.visibility == GONE) continue;
        Lp.Relative lp = (Lp.Relative) c.lp;
        int[] r = rules.get(c);
        vertical(c, lp, r, rules, myH, c.vBaseline());
        c.vMeasureTo(childSpec(lp.l, lp.r, lp.width, lp.leftMargin, lp.rightMargin, padLeft, padRight, myW),
            childSpec(lp.t, lp.b, lp.height, lp.topMargin, lp.bottomMargin, padTop, padBottom, myH));
        offV |= positionV(c, lp, r, myH, wrapH);
        if (wrapW) width = Math.max(width, rtl ? myW < 0 ? lp.r + lp.rightMargin : myW - lp.l + lp.leftMargin : lp.r + lp.rightMargin);
        if (wrapH) height = Math.max(height, lp.b + lp.bottomMargin);
      }
      baselineView = null;
      for (Widget c : vs) if (c.visibility != GONE) {
        Lp.Relative lp = (Lp.Relative) c.lp;
        if (baselineView == null || lp.t < ((Lp.Relative) baselineView.lp).t || lp.t == ((Lp.Relative) baselineView.lp).t && lp.l < ((Lp.Relative) baselineView.lp).l) baselineView = c;
      }
      if (wrapW) {
        width += padRight;
        if (lp != null && lp.width >= 0) width = Math.max(width, lp.width);
        width = resolveSize(Math.max(width, suggestedWidth()), ws);
        if (offH) for (Widget c : widgets()) if (c.visibility != GONE) {
          Lp.Relative lp = (Lp.Relative) c.lp;
          int[] r = rules.get(c);
          if (r[13] != 0 || r[14] != 0) { lp.l = (width - c.measuredWidth) / 2; lp.r = lp.l + c.measuredWidth; }
          else if (r[11] != 0) { lp.l = width - padRight - c.measuredWidth; lp.r = lp.l + c.measuredWidth; }
        }
      }
      if (wrapH) {
        height += padBottom;
        if (lp != null && lp.height >= 0) height = Math.max(height, lp.height);
        height = resolveSize(Math.max(height, suggestedHeight()), hs);
        if (offV) for (Widget c : widgets()) if (c.visibility != GONE) {
          Lp.Relative lp = (Lp.Relative) c.lp;
          int[] r = rules.get(c);
          if (r[13] != 0 || r[15] != 0) { lp.t = (height - c.measuredHeight) / 2; lp.b = lp.t + c.measuredHeight; }
          else if (r[12] != 0) { lp.t = height - padBottom - c.measuredHeight; lp.b = lp.t + c.measuredHeight; }
        }
      }
      int g = Gravity.absolute(gravity, rtl);
      boolean moveX = (g & 7) != 3 && (g & 7) != 0, moveY = (g & 0x70) != 0x30 && (g & 0x70) != 0;
      if (moveX || moveY) {
        int l = Integer.MAX_VALUE, t = l, rr = Integer.MIN_VALUE, b = rr;
        for (Widget c : widgets()) if (c.visibility != GONE && (c.id != ignore || ignore == -1)) {
          Lp.Relative lp = (Lp.Relative) c.lp;
          l = Math.min(l, lp.l - lp.leftMargin);
          t = Math.min(t, lp.t - lp.topMargin);
          rr = Math.max(rr, lp.r + lp.rightMargin);
          b = Math.max(b, lp.b + lp.bottomMargin);
        }
        if (l != Integer.MAX_VALUE) {
          int[] box = Gravity.apply(g, rr - l, b - t, padLeft, padTop, width - padRight, height - padBottom, false);
          int dx = moveX ? box[0] - l : 0, dy = moveY ? box[1] - t : 0;
          for (Widget c : widgets()) if (c.visibility != GONE && (c.id != ignore || ignore == -1)) {
            Lp.Relative lp = (Lp.Relative) c.lp;
            lp.l += dx;
            lp.r += dx;
            lp.t += dy;
            lp.b += dy;
          }
        }
      }
      if (rtl && wrapW && myW > 0) for (Widget c : widgets()) if (c.visibility != GONE) {
        Lp.Relative lp = (Lp.Relative) c.lp;
        lp.l -= myW - width;
        lp.r -= myW - width;
      }
      setMeasuredDimension(width, height);
    }
    private int childSpec(int start, int end, int size, int ms, int me, int ps, int pe, int room) {
      if (room < 0) {
        if (start != NONE && end != NONE) return spec(Math.max(0, end - start), EXACTLY);
        return size >= 0 ? spec(size, EXACTLY) : 0;
      }
      int s = start == NONE ? ps + ms : start, e = end == NONE ? room - pe - me : end, max = e - s;
      if (start != NONE && end != NONE) return spec(Math.max(0, max), EXACTLY);
      if (size >= 0) return spec(max >= 0 ? Math.min(max, size) : size, EXACTLY);
      if (size == Lp.MATCH) return spec(Math.max(0, max), EXACTLY);
      return max >= 0 ? spec(max, AT_MOST) : 0;
    }
    private void horizontal(Widget c, Lp.Relative lp, int[] r, Map<Widget, int[]> rules, int room) {
      lp.l = lp.r = NONE;
      Widget o = related(r[0], 0, rules);
      if (o != null) { Lp.Relative a = (Lp.Relative) o.lp; lp.r = a.l - a.leftMargin - lp.rightMargin; }
      else if (lp.alignWithParent && r[0] != 0 && room >= 0) lp.r = room - padRight - lp.rightMargin;
      o = related(r[1], 1, rules);
      if (o != null) { Lp.Relative a = (Lp.Relative) o.lp; lp.l = a.r + a.rightMargin + lp.leftMargin; }
      else if (lp.alignWithParent && r[1] != 0) lp.l = padLeft + lp.leftMargin;
      o = related(r[5], 5, rules);
      if (o != null) lp.l = ((Lp.Relative) o.lp).l + lp.leftMargin;
      else if (lp.alignWithParent && r[5] != 0) lp.l = padLeft + lp.leftMargin;
      o = related(r[7], 7, rules);
      if (o != null) lp.r = ((Lp.Relative) o.lp).r - lp.rightMargin;
      else if (lp.alignWithParent && r[7] != 0 && room >= 0) lp.r = room - padRight - lp.rightMargin;
      if (r[9] != 0) lp.l = padLeft + lp.leftMargin;
      if (r[11] != 0 && room >= 0) lp.r = room - padRight - lp.rightMargin;
    }
    private void vertical(Widget c, Lp.Relative lp, int[] r, Map<Widget, int[]> rules, int room, int baseline) {
      Widget o = related(r[4], 4, rules);
      if (o != null && o.vBaseline() != -1) {
        int at = ((Lp.Relative) o.lp).t + o.vBaseline();
        if (baseline != -1) at -= baseline;
        lp.t = at;
        lp.b = NONE;
        return;
      }
      lp.t = lp.b = NONE;
      o = related(r[2], 2, rules);
      if (o != null) { Lp.Relative a = (Lp.Relative) o.lp; lp.b = a.t - a.topMargin - lp.bottomMargin; }
      else if (lp.alignWithParent && r[2] != 0 && room >= 0) lp.b = room - padBottom - lp.bottomMargin;
      o = related(r[3], 3, rules);
      if (o != null) { Lp.Relative a = (Lp.Relative) o.lp; lp.t = a.b + a.bottomMargin + lp.topMargin; }
      else if (lp.alignWithParent && r[3] != 0) lp.t = padTop + lp.topMargin;
      o = related(r[6], 6, rules);
      if (o != null) lp.t = ((Lp.Relative) o.lp).t + lp.topMargin;
      else if (lp.alignWithParent && r[6] != 0) lp.t = padTop + lp.topMargin;
      o = related(r[8], 8, rules);
      if (o != null) lp.b = ((Lp.Relative) o.lp).b - lp.bottomMargin;
      else if (lp.alignWithParent && r[8] != 0 && room >= 0) lp.b = room - padBottom - lp.bottomMargin;
      if (r[10] != 0) lp.t = padTop + lp.topMargin;
      if (r[12] != 0 && room >= 0) lp.b = room - padBottom - lp.bottomMargin;
    }
    private boolean positionH(Widget c, Lp.Relative lp, int[] r, int room, boolean wrap) {
      int w = c.measuredWidth;
      if (lp.l == NONE && lp.r != NONE) lp.l = lp.r - w;
      else if (lp.l != NONE && lp.r == NONE) lp.r = lp.l + w;
      else if (lp.l == NONE) {
        if (r[13] != 0 || r[14] != 0) {
          if (!wrap) lp.l = (room - w) / 2;
          else lp.l = padLeft + lp.leftMargin;
          lp.r = lp.l + w;
          return true;
        }
        if (rtl() && room >= 0) { lp.r = room - padRight - lp.rightMargin; lp.l = lp.r - w; }
        else { lp.l = padLeft + lp.leftMargin; lp.r = lp.l + w; }
      }
      return r[11] != 0;
    }
    private boolean positionV(Widget c, Lp.Relative lp, int[] r, int room, boolean wrap) {
      int h = c.measuredHeight;
      if (lp.t == NONE && lp.b != NONE) lp.t = lp.b - h;
      else if (lp.t != NONE && lp.b == NONE) lp.b = lp.t + h;
      else if (lp.t == NONE) {
        if (r[13] != 0 || r[15] != 0) {
          lp.t = wrap ? padTop + lp.topMargin : (room - h) / 2;
          lp.b = lp.t + h;
          return true;
        }
        lp.t = padTop + lp.topMargin;
        lp.b = lp.t + h;
      }
      return r[12] != 0;
    }
    @Override void onLayout(boolean changed, int l, int t, int r, int b) {
      for (Widget c : widgets()) if (c.visibility != GONE) { Lp.Relative lp = (Lp.Relative) c.lp; c.vLayoutTo(lp.l, lp.t, lp.r, lp.b); }
    }
    @Override Object getAccessibilityClassName() { return "android.widget.RelativeLayout"; }
  }

  static final class Table extends Linear {
    private boolean shrinkAll, stretchAll;
    private final java.util.Set<Integer> shrink = new java.util.TreeSet<>(), stretch = new java.util.TreeSet<>(), collapsed = new java.util.TreeSet<>();
    int[] widths = {};
    Table(Vm vm, Obj peer) { super(vm, peer); orientation = 1; }
    @Override void styled(Attrs a) {
      super.styled(a);
      setOrientation(1);
      stretchAll = parse(a.string(A.stretchColumns), stretch);
      shrinkAll = parse(a.string(A.shrinkColumns), shrink);
      parse(a.string(A.collapseColumns), collapsed);
    }
    private static boolean parse(String s, java.util.Set<Integer> out) {
      if (s == null) return false;
      if (s.trim().equals("*")) return true;
      for (String part : s.split(",")) try { out.add(Integer.parseInt(part.trim())); } catch (NumberFormatException e) { /* Android skips it too */ }
      return false;
    }
    void setColumnCollapsed(int c, boolean v) { if (v) collapsed.add(c); else collapsed.remove(c); vRequestLayout(); }
    boolean isColumnCollapsed(int c) { return collapsed.contains(c); }
    void setColumnStretchable(int c, boolean v) { if (v) stretch.add(c); else stretch.remove(c); vRequestLayout(); }
    boolean isColumnStretchable(int c) { return stretchAll || stretch.contains(c); }
    void setColumnShrinkable(int c, boolean v) { if (v) shrink.add(c); else shrink.remove(c); vRequestLayout(); }
    boolean isColumnShrinkable(int c) { return shrinkAll || shrink.contains(c); }
    void setStretchAllColumns(boolean v) { stretchAll = v; }
    void setShrinkAllColumns(boolean v) { shrinkAll = v; }
    @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.Table; }
    @Override Lp.Linear make() { return Lp.make(vm, "Landroid/widget/TableLayout$LayoutParams;", Lp.Table.class); }
    @Override Lp generateDefaultLayoutParams() { return make(); }
    @Override Lp generateLayoutParams(Obj set) { Lp lp = make(); lp.init((Obj) context, set); return lp; }
    @Override Lp copy(Lp src) { Lp lp = make(); lp.init(src); /* the size only, as on a phone */ return lp; }

    @Override void onMeasure(int ws, int hs) {
      int columns = 0;
      List<Row> rows = new ArrayList<>();
      for (Widget w : widgets()) if (w instanceof Row r) {
        r.lp.height = Lp.WRAP; // whatever its layout says
        rows.add(r);
        columns = Math.max(columns, r.columns());
      }
      widths = new int[columns];
      for (Row r : rows) if (r.visibility != GONE) r.natural(ws, widths, collapsed);
      if (columns > 0) {
        int sum = 0;
        for (int w : widths) sum += w;
        int room = size(ws) - padLeft - padRight;
        if (mode(ws) != 0 && sum > room && (shrinkAll || !shrink.isEmpty())) spread(room - sum, shrinkAll, shrink);
        else if (sum < room && mode(ws) != 0 && (stretchAll || !stretch.isEmpty())) spread(room - sum, stretchAll, stretch);
      }
      for (Row r : rows) r.forced = widths;
      super.onMeasure(ws, hs);
    }
    // Finding the columns measures every cell, so every row has to place its cells again.
    @Override void requestLayout() {
      for (Widget w : widgets()) w.forceLayout();
      super.requestLayout();
    }
    private void spread(int extra, boolean all, java.util.Set<Integer> which) {
      // The columns are no longer as wide as their cells just measured: each row has to give its cells their room again.
      for (Widget w : widgets()) if (w instanceof Row) w.forceLayout();
      int count = all ? widths.length : which.size(), share = extra / count, beyond = 0;
      for (int i = 0; i < widths.length; i++) if (all) widths[i] += share;
      if (all) return;
      for (int i : which) if (i < widths.length) widths[i] += share; else beyond++;
      if (beyond == 0 || beyond == count) return;
      share = beyond * share / (count - beyond); // what columns that do not exist would have had
      for (int i : which) if (i < widths.length) widths[i] = share > widths[i] ? 0 : widths[i] + share;
    }
  }

  static final class Row extends Linear {
    int[] forced;
    Row(Vm vm, Obj peer) { super(vm, peer); }
    @Override boolean checkLayoutParams(Lp lp) { return lp instanceof Lp.Row; }
    @Override Lp.Linear make() { return Lp.make(vm, "Landroid/widget/TableRow$LayoutParams;", Lp.Row.class); }
    @Override Lp generateDefaultLayoutParams() { return make(); }
    @Override Lp generateLayoutParams(Obj set) { Lp lp = make(); lp.init((Obj) context, set); return lp; }
    @Override Lp copy(Lp src) { Lp lp = make(); lp.init(src); return lp; }
    int getVirtualChildCount() { return columns(); }
    View getVirtualChildAt(int i) {
      int at = 0;
      for (Widget c : widgets()) { Lp.Row lp = (Lp.Row) c.lp; at = Math.max(at, lp.column); if (i >= at && i < at + lp.span) return c; at += lp.span; }
      return null;
    }
    int columns() {
      int at = 0;
      for (Widget c : widgets()) { Lp.Row lp = (Lp.Row) c.lp; at = Math.max(at, lp.column) + lp.span; }
      return at;
    }
    void natural(int ws, int[] widths, java.util.Set<Integer> collapsed) {
      int at = 0;
      List<int[]> spans = new ArrayList<>();
      for (Widget c : widgets()) {
        Lp.Row lp = (Lp.Row) c.lp;
        at = Math.max(at, lp.column);
        if (c.visibility != GONE && !collapsed.contains(at)) {
          int s = lp.width == Lp.WRAP ? getChildMeasureSpec(ws, 0, Lp.WRAP) : lp.width == Lp.MATCH ? spec(size(ws), 0) : spec(lp.width, EXACTLY);
          c.vMeasureTo(s, 0);
          int w = c.measuredWidth + lp.leftMargin + lp.rightMargin;
          if (lp.span == 1) widths[at] = Math.max(widths[at], w); else spans.add(new int[]{at, lp.span, w});
        }
        at += lp.span;
      }
      for (int[] s : spans) {
        int have = 0;
        for (int i = 0; i < s[1]; i++) have += widths[s[0] + i];
        if (have < s[2]) widths[s[0] + s[1] - 1] += s[2] - have;
      }
    }
    // A row is a horizontal line whose cells are as wide as their columns, and whose weights share what that leaves.
    @Override void onMeasure(int ws, int hs) { measure(ws, hs, false); }
    @Override int skipped(int index) {
      if (forced == null) return 0;
      List<Widget> all = widgets();
      int at = 0, from = 0;
      for (int i = 0; i < all.size() && i <= index; i++) {
        Lp.Row lp = (Lp.Row) all.get(i).lp;
        from = at;
        at = Math.max(at, lp.column);
        if (i < index) at += lp.span;
      }
      int out = 0;
      for (int i = from; i < at && i < forced.length; i++) out += forced[i];
      return out;
    }
    @Override void cell(Widget c, int index, int ws, int usedWidth, int hs, int usedHeight) {
      if (forced == null) { super.cell(c, index, ws, usedWidth, hs, usedHeight); return; }
      Lp.Row lp = (Lp.Row) c.lp;
      List<Widget> all = widgets();
      int at = 0, room = 0;
      for (int i = 0; i < index; i++) { Lp.Row o = (Lp.Row) all.get(i).lp; at = Math.max(at, o.column) + o.span; }
      at = Math.max(at, lp.column);
      for (int i = at; i < at + lp.span && i < forced.length; i++) room += forced[i];
      boolean own = lp.gravity >= 0 && (lp.gravity & 7) != 0;
      c.vMeasureTo(spec(Math.max(0, room - lp.leftMargin - lp.rightMargin), own ? AT_MOST : EXACTLY),
          getChildMeasureSpec(hs, padTop + padBottom + lp.topMargin + lp.bottomMargin + usedHeight, lp.height));
      lp.after = own ? room - c.measuredWidth : 0;
      lp.before = !own ? 0 : switch (Gravity.absolute(lp.gravity, rtl()) & 7) { case 5 -> lp.after; case 1 -> lp.after / 2; default -> 0; };
    }
  }

  static class Absolute extends Group {
    Absolute(Vm vm, Obj peer) { super(vm, peer); }
    @Override Lp make() { return Lp.make(vm, "Landroid/view/ViewGroup$MarginLayoutParams;", Lp.Margin.class); }
    @Override void onMeasure(int ws, int hs) {
      measureChildren(ws, hs);
      int w = 0, h = 0;
      for (Widget c : widgets()) if (c.visibility != GONE) { w = Math.max(w, c.measuredWidth); h = Math.max(h, c.measuredHeight); }
      setMeasuredDimension(resolveSizeAndState(Math.max(w + padLeft + padRight, suggestedWidth()), ws, 0), resolveSizeAndState(Math.max(h + padTop + padBottom, suggestedHeight()), hs, 0));
    }
    @Override void onLayout(boolean changed, int l, int t, int r, int b) {
      for (Widget c : widgets()) if (c.visibility != GONE) c.vLayoutTo(padLeft, padTop, padLeft + c.measuredWidth, padTop + c.measuredHeight);
    }
  }

  static final class Space extends Widget {
    Space(Vm vm, Obj peer) { super(vm, peer); }
    @Override void styled(Attrs a) { super.styled(a); if (visibility == VISIBLE) visibility = INVISIBLE; }
    @Override void draw(Obj canvas) {}
    @Override void onMeasure(int ws, int hs) { setMeasuredDimension(limit(suggestedWidth(), ws), limit(suggestedHeight(), hs)); }
    private static int limit(int size, int spec) { return switch (mode(spec)) { case AT_MOST -> Math.min(size, size(spec)); case EXACTLY -> size(spec); default -> size; }; }
  }

  static final class Stub extends Widget {
    int layout, inflated;
    Object listener;
    private View result;
    private Obj inflater;
    Stub(Vm vm, Obj peer) { super(vm, peer); }
    void init(Obj context, int layout) { init(context); this.layout = layout; }
    @Override void styled(Attrs a) {
      super.styled(a);
      layout = a.res(A.layout, 0);
      inflated = a.res(A.inflatedId, -1);
      visibility = GONE;
      setWillNotDraw(true);
    }
    int getInflatedId() { return inflated; }
    void setInflatedId(int v) { inflated = v; }
    int getLayoutResource() { return layout; }
    void setLayoutResource(int v) { layout = v; }
    void setLayoutInflater(Obj v) { inflater = v; }
    Obj getLayoutInflater() { return inflater; }
    void setOnInflateListener(Object o) { listener = o; }
    @Override void onMeasure(int w, int h) { setMeasuredDimension(0, 0); }
    @Override void draw(Obj canvas) {}
    @Override void setVisibility(int v) {
      if (result instanceof Widget w) w.setVisibility(v);
      else if (result == null) { visibility = v; if (v == VISIBLE || v == INVISIBLE) inflate(); }
    }
    View inflate() {
      if (!(parent instanceof Group g)) throw new Vm.Thrown(new IllegalStateException("ViewStub must have a non-null ViewGroup viewParent"));
      if (layout == 0) throw new Vm.Thrown(new IllegalArgumentException("ViewStub must have a valid layoutResource"));
      Obj made = (Obj) vm.call(inflater != null ? inflater : Layouts.from(vm, (Obj) context), "inflate",
          "(ILandroid/view/ViewGroup;Z)Landroid/view/View;", layout, g.peer, 0);
      Widget w = (Widget) made.data;
      if (inflated != -1) w.id = inflated;
      int index = g.children.indexOf(this);
      g.removeViewInLayout(this);
      if (lp != null) g.addView(w, index, lp); else g.addView(w, index);
      result = w;
      if (listener != null) vm.call(listener, "onInflate", "(Landroid/view/ViewStub;Landroid/view/View;)V", peer, made);
      return w;
    }
  }

  /** ViewAnimator and its subclasses: one child is visible at a time. */
  static final class Flip extends Frame {
    int which, interval = 3000;
    boolean firstTime = true, animateFirst = true, started, auto;
    Obj in, out;
    private Object factory;
    private Object turn;
    Flip(Vm vm, Obj peer) { super(vm, peer); }
    @Override void styled(Attrs a) {
      super.styled(a);
      int i = a.res(A.inAnimation, 0), o = a.res(A.outAnimation, 0);
      if (i > 0) in = Animations.load(vm, (Obj) context, i);
      if (o > 0) out = Animations.load(vm, (Obj) context, o);
      animateFirst = a.b(A.animateFirstView, true);
      interval = a.i(A.flipInterval, 3000);
      auto = a.b(A.autoStart, false);
    }
    void setDisplayedChild(int v) {
      int n = children.size();
      which = v >= n ? 0 : v < 0 ? n - 1 : v;
      boolean had = getFocusedChild() != null;
      show(which, !firstTime || animateFirst);
      if (had) requestFocus(2);
    }
    int getDisplayedChild() { return which; }
    void showNext() { setDisplayedChild(which + 1); }
    void showPrevious() { setDisplayedChild(which - 1); }
    View getCurrentView() { return getChildAt(which); }
    private void show(int index, boolean animate) {
      List<Widget> all = widgets();
      for (int i = 0; i < all.size(); i++) {
        Widget c = all.get(i);
        if (i == index) {
          if (animate && in != null) c.startAnimation(in);
          c.setVisibility(VISIBLE);
          firstTime = false;
        } else {
          if (animate && out != null && c.visibility == VISIBLE) c.startAnimation(out);
          else if (c.animation != null) c.clearAnimation();
          c.setVisibility(GONE);
        }
      }
    }
    @Override void addView(View child, int index, Lp lp) {
      super.addView(child, index, lp);
      if (child instanceof Widget w) w.setVisibility(children.size() == 1 ? VISIBLE : GONE);
      if (index >= 0 && which >= index && children.size() > 1) setDisplayedChild(which + 1);
    }
    @Override void removeAllViews() { super.removeAllViews(); which = 0; firstTime = true; }
    Obj getInAnimation() { return in; }
    Obj getOutAnimation() { return out; }
    @Hosts.Sig("(Landroid/view/animation/Animation;)") void setInAnimation(Obj a) { in = a; }
    @Hosts.Sig("(Landroid/view/animation/Animation;)") void setOutAnimation(Obj a) { out = a; }
    void setInAnimation(Obj context, int id) { in = Animations.load(vm, context, id); }
    void setOutAnimation(Obj context, int id) { out = Animations.load(vm, context, id); }
    void setAnimateFirstView(boolean v) { animateFirst = v; }
    boolean getAnimateFirstView() { return animateFirst; }
    // ViewSwitcher and its text and image kinds
    void setFactory(Object f) { factory = f; next(); next(); }
    private void next() {
      Widget w = (Widget) ((Obj) vm.call(factory, "makeView", "()Landroid/view/View;")).data;
      Lp lp = w.lp != null ? w.lp : Views.frame(vm, Lp.MATCH, Lp.WRAP);
      addView(w, -1, lp);
    }
    View getNextView() { return getChildAt(which == 0 ? 1 : 0); }
    void reset() { firstTime = true; for (Widget w : widgets()) w.setVisibility(GONE); }
    void setText(Object v) { ((Text) getNextView()).setText(v); showNext(); }
    void setCurrentText(Object v) { ((Text) getCurrentView()).setText(v); }
    void setImageResource(int v) { ((Image) getNextView()).setImageResource(v); showNext(); }
    void setImageDrawable(Obj v) { ((Image) getNextView()).setImageDrawable(v); showNext(); }
    // ViewFlipper
    void setFlipInterval(int v) { interval = v; }
    int getFlipInterval() { return interval; }
    void setAutoStart(boolean v) { auto = v; }
    boolean isAutoStart() { return auto; }
    boolean isFlipping() { return started; }
    void startFlipping() { started = true; tick(); }
    void stopFlipping() { started = false; turn = null; }
    private void tick() {
      Object token = turn = new Object();
      vm.framework.loopers.postMain(() -> { if (turn == token && started && attached) { showNext(); tick(); } }, interval);
    }
    @Override void onAttachedToWindow() { super.onAttachedToWindow(); if (auto) startFlipping(); else if (started) tick(); }
    @Override void onDetachedFromWindow() { turn = null; super.onDetachedFromWindow(); }
  }
}
