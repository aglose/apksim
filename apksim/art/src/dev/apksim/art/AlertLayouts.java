package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** The views that only the platform's own dialog layouts name. To the app each is its nearest public class. */
final class AlertLayouts {
  private AlertLayouts() {}

  /** A view for a com.android.internal name in one of the platform's layouts, or null for one that is not here. */
  static View make(Vm vm, String name, Obj context, Obj attrs) {
    Obj peer;
    Widget made;
    switch (name) {
      case "com.android.internal.widget.AlertDialogLayout" -> made = new Panels(vm, peer = vm.allocate("Landroid/widget/LinearLayout;"));
      case "com.android.internal.widget.ButtonBarLayout" -> made = new Buttons(vm, peer = vm.allocate("Landroid/widget/LinearLayout;"));
      case "com.android.internal.widget.DialogTitle" -> made = new Title(vm, peer = vm.allocate("Landroid/widget/TextView;"));
      case "com.android.internal.app.AlertController$RecycleListView" -> made = new Rows(vm, peer = vm.allocate("Landroid/widget/ListView;"));
      default -> { return null; }
    }
    peer.data = made;
    made.init(context, attrs);
    return made;
  }
  static int id(Vm vm, String name) { return vm.resources.identifier(name, "id", "android"); }

  /**
   * A title, content and buttons, one below the other. The title and one row of buttons get their height first,
   * then the buttons what more they ask for, and the content what is left.
   */
  static final class Panels extends Box.Linear {
    Panels(Vm vm, Obj peer) { super(vm, peer); }

    @Override void onMeasure(int ws, int hs) { if (!panels(ws, hs)) super.onMeasure(ws, hs); }
    private boolean panels(int ws, int hs) {
      int topId = id(vm, "topPanel"), buttonId = id(vm, "buttonPanel"), contentId = id(vm, "contentPanel"), customId = id(vm, "customPanel");
      Widget top = null, buttons = null, middle = null;
      for (View v : children) {
        if (v.visibility == GONE) continue;
        Widget w = (Widget) v;
        if (w.id == topId) top = w;
        else if (w.id == buttonId) buttons = w;
        else if ((w.id == contentId || w.id == customId) && middle == null) middle = w;
        else return false; // both content and a custom view, or a child this knows nothing of
      }
      int room = size(hs), mode = mode(hs), used = padTop + padBottom, state = 0;
      if (top != null) {
        measure(top, ws, 0);
        used += top.measuredHeight;
        state |= top.measuredState;
      }
      int least = 0, more = 0, given = 0;
      if (buttons != null) {
        measure(buttons, ws, 0);
        least = minimum(buttons);
        more = buttons.measuredHeight - least;
        used += least;
        state |= buttons.measuredState;
      }
      if (middle != null) {
        measure(middle, ws, mode == 0 ? 0 : Math.max(0, room - used) | mode);
        given = middle.measuredHeight;
        used += given;
        state |= middle.measuredState;
      }
      int left = room - used;
      if (buttons != null) {
        int extra = Math.min(left, more);
        if (extra > 0) { left -= extra; least += extra; used += extra; }
        measure(buttons, ws, least | EXACTLY);
        state |= buttons.measuredState;
      }
      if (middle != null && left > 0) {
        measure(middle, ws, given + left | mode);
        used += middle.measuredHeight - given;
        state |= middle.measuredState;
      }
      int wide = 0;
      for (View v : children) if (v.visibility != GONE) wide = Math.max(wide, v.measuredWidth);
      setMeasuredDimension(resolveSizeAndState(wide + padLeft + padRight, ws, state), resolveSizeAndState(used, hs, 0));
      if (mode(ws) == EXACTLY) return true;
      for (View v : children) // every panel as wide as the widest
        if (v.visibility != GONE && ((Widget) v).lp.width == Lp.MATCH) {
          Lp lp = ((Widget) v).lp;
          int height = lp.height;
          lp.height = v.measuredHeight;
          measureChildWithMargins(v, measuredWidth | EXACTLY, 0, hs, 0);
          lp.height = height;
        }
      return true;
    }
    private void measure(Widget v, int ws, int hs) { vm.call(v.peer, "measure", "(II)V", ws, hs); }
    private static int minimum(Widget v) {
      return v.minimumHeight > 0 ? v.minimumHeight : v instanceof Group && v.children.size() == 1 ? minimum((Widget) v.children.get(0)) : 0;
    }
  }

  /** Buttons side by side, or stacked where they do not fit. */
  static final class Buttons extends Box.Linear {
    private boolean stacked;
    private int before = -1;
    Buttons(Vm vm, Obj peer) { super(vm, peer); }

    @Override void onMeasure(int ws, int hs) {
      if (size(ws) > before && stacked) stack(false);
      before = size(ws);
      boolean again = !stacked && mode(ws) == EXACTLY;
      super.onMeasure(again ? size(ws) | AT_MOST : ws, hs);
      if (!stacked && (measuredState & 0xff000000) == 0x01000000) { stack(true); again = true; }
      if (again) super.onMeasure(ws, hs);
      int first = shown(0), least = 0;
      if (first >= 0) {
        Widget w = (Widget) children.get(first);
        Lp.Margin m = (Lp.Margin) w.lp;
        least = padTop + w.measuredHeight + m.topMargin + m.bottomMargin;
        if (!stacked) least += padBottom;
        else {
          int second = shown(first + 1);
          if (second >= 0) least += children.get(second).padTop + Math.round(16 * Resources.units().dp()); // the next one peeks out
        }
      }
      if (minimumHeight != least) setMinimumHeight(least);
    }
    private int shown(int from) {
      for (int i = from; i < children.size(); i++) if (children.get(i).visibility == 0) return i;
      return -1;
    }
    private void stack(boolean on) {
      stacked = on;
      setOrientation(on ? 1 : 0);
      setGravity(on ? 0x800005 : 0x50);
      View spacer = find(id(vm, "spacer"));
      if (spacer != null) ((Widget) spacer).setVisibility(on ? GONE : INVISIBLE);
      for (int i = children.size() - 2; i >= 0; i--) bringChildToFront(children.get(i));
    }
  }

  /** One line, or two smaller ones for a long title. */
  static final class Title extends Text {
    Title(Vm vm, Obj peer) { super(vm, peer); }
    @Override void onMeasure(int ws, int hs) {
      super.onMeasure(ws, hs);
      if (layout == null) return;
      int lines = (int) vm.call(layout, "getLineCount", "()I");
      if (lines == 0 || (int) vm.call(layout, "getEllipsisCount", "(I)I", lines - 1) == 0) return;
      setSingleLine(false);
      setMaxLines(2);
      Resources.Value look = Themes.of(vm, (Obj) context).attribute(vm.resources, A.textAppearanceMedium);
      int size = look == null || look.type() != 1 ? 0 : Attrs.style(vm, (Obj) context, look.data()).px(A.textSize, 0);
      if (size != 0) setTextSize(0, size);
      super.onMeasure(ws, hs);
    }
  }

  static final class Rows extends Lists.Rows {
    private int noTitle, noButtons;
    Rows(Vm vm, Obj peer) { super(vm, peer); }
    @Override void styled(Attrs a) {
      super.styled(a);
      noTitle = a.px(A.paddingTopNoTitle, -1);
      noButtons = a.px(A.paddingBottomNoButtons, -1);
    }
    void near(boolean title, boolean buttons) {
      if (!title || !buttons) setPadding(padLeft, title || noTitle < 0 ? padTop : noTitle, padRight, buttons || noButtons < 0 ? padBottom : noButtons);
    }
  }
}
