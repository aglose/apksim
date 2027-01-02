package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.Activity;
import android.content.Context;
import android.content.res.TypedArray;
import android.util.AttributeSet;
import android.view.View;
import android.view.ViewGroup;
import android.widget.*;
import java.util.ArrayList;
import java.util.List;

/** Lists of colours read as one colour, copies of layout parameters, groups that look as their children do, and paddings said twice. */
final class StateFacts {
  static final class Frame extends FrameLayout {
    final List<String> log = new ArrayList<>();
    Frame(Context c) { super(c); }
    public Frame(Context c, AttributeSet a) { super(c, a); }
    @Override public void childDrawableStateChanged(View child) {
      String was = states(this);
      super.childDrawableStateChanged(child);
      if (log != null && !was.equals(states(this))) log.add(states(this));
    }
  }

  static String states(View v) {
    StringBuilder out = new StringBuilder();
    boolean focused = false, selected = false, pressed = false;
    for (int s : v.getDrawableState()) {
      focused |= s == android.R.attr.state_focused;
      selected |= s == android.R.attr.state_selected;
      pressed |= s == android.R.attr.state_pressed;
    }
    return out.append(focused ? "f" : "-").append(selected ? "s" : "-").append(pressed ? "p" : "-").toString();
  }

  static void run(Activity c) {
    params(c);
    say("color.list", () -> {
      TypedArray a = c.obtainStyledAttributes(R.style.StateColors, new int[] {android.R.attr.textColor, android.R.attr.textSize, android.R.attr.textColorHint});
      String out = Integer.toHexString(a.getColor(0, 0)) + " " + Integer.toHexString(a.getColorStateList(0).getDefaultColor()) + " " + a.getColor(2, 7) + " " + Integer.toHexString(c.getColor(R.color.state_text));
      try { out += " " + a.getColor(1, 7); } catch (UnsupportedOperationException e) { out += " refused"; }
      a.recycle();
      return out;
    });
  }

  /** Which constructor copies the margins is settled when the app is compiled. */
  private static void params(Activity c) {
    ViewGroup.MarginLayoutParams from = new ViewGroup.MarginLayoutParams(30, 40);
    from.setMargins(1, 2, 3, 4);
    ViewGroup.LayoutParams plain = from;
    LinearLayout.LayoutParams row = new LinearLayout.LayoutParams(50, 60, 2);
    row.setMargins(5, 6, 7, 8);
    say("params.new", () -> all(new FrameLayout.LayoutParams(plain), new FrameLayout.LayoutParams(from), new LinearLayout.LayoutParams(plain), new LinearLayout.LayoutParams(from), new LinearLayout.LayoutParams(row),
        new RelativeLayout.LayoutParams(plain), new RelativeLayout.LayoutParams(from), new TableLayout.LayoutParams(plain), new TableLayout.LayoutParams(from), new TableRow.LayoutParams(plain), new TableRow.LayoutParams(from),
        new GridLayout.LayoutParams(plain), new GridLayout.LayoutParams(from), new Toolbar.LayoutParams(plain), new Toolbar.LayoutParams(from), new ViewGroup.MarginLayoutParams(plain), new ViewGroup.MarginLayoutParams(from)));
    say("params.add", () -> {
      StringBuilder out = new StringBuilder();
      for (ViewGroup g : new ViewGroup[] {new FrameLayout(c), new LinearLayout(c), new RelativeLayout(c), new TableLayout(c), new TableRow(c), new GridLayout(c), new Toolbar(c), new RadioGroup(c)}) {
        View v = new View(c), w = new View(c);
        g.addView(v, from);
        g.addView(w, g instanceof LinearLayout ? new FrameLayout.LayoutParams(row) : row);
        out.append(all(v.getLayoutParams(), w.getLayoutParams())).append(' ');
      }
      return out;
    });
  }
  private static String all(ViewGroup.LayoutParams... list) {
    StringBuilder out = new StringBuilder();
    for (ViewGroup.LayoutParams p : list) {
      ViewGroup.MarginLayoutParams m = (ViewGroup.MarginLayoutParams) p;
      out.append(m.width).append('x').append(m.height).append('+').append(m.leftMargin).append(',').append(m.topMargin).append(',').append(m.rightMargin).append(',').append(m.bottomMargin);
      if (p instanceof LinearLayout.LayoutParams) out.append('*').append(((LinearLayout.LayoutParams) p).weight);
      out.append(' ');
    }
    return out.toString().trim();
  }

  static void live(Main c) {
    View all = c.child(R.layout.states);
    Frame outer = all.findViewById(R.id.s_outer);
    View inner = all.findViewById(R.id.s_inner), field = all.findViewById(R.id.s_field), other = all.findViewById(R.id.s_other);
    say("states.up", () -> {
      other.requestFocus();
      String out = outer.addStatesFromChildren() + " " + states(outer);
      outer.log.clear();
      field.requestFocus();
      out += " " + states(inner) + states(outer) + outer.log;
      field.setSelected(true);
      outer.setPressed(true);
      out += " " + states(outer);
      outer.setPressed(false);
      other.requestFocus();
      out += " " + states(outer);
      field.setSelected(false);
      ((ViewGroup) inner).setAddStatesFromChildren(false);
      field.requestFocus();
      return out + " " + states(outer);
    });
    for (int id : new int[] {R.id.s_both, R.id.s_start, R.id.s_wide, R.id.s_left}) {
      TextView v = all.findViewById(id);
      say("padding." + c.getResources().getResourceEntryName(id), () -> {
        String out = pads(v) + " " + v.isPaddingRelative();
        v.setLayoutDirection(View.LAYOUT_DIRECTION_RTL);
        return out + " " + pads(v);
      });
    }
    c.root.removeAllViews();
  }
  private static String pads(View v) { return v.getPaddingLeft() + "," + v.getPaddingTop() + "," + v.getPaddingRight() + "," + v.getPaddingBottom(); }
}
