package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.Activity;
import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.drawable.ColorDrawable;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.View.MeasureSpec;
import android.view.Window;
import android.view.accessibility.AccessibilityNodeInfo;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.widget.ArrayAdapter;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.ProgressBar;
import android.widget.RadioGroup;
import android.widget.TextView;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

/** Settings of views that are easy to accept and forget. */
final class MoreFacts {
  static final class Told extends EditText {
    final StringBuilder told = new StringBuilder();
    Told(Activity c) { super(c); }
    @Override public void onBeginBatchEdit() { super.onBeginBatchEdit(); if (told != null) told.append('('); }
    @Override public void onEndBatchEdit() { super.onEndBatchEdit(); if (told != null) told.append(')'); }
  }

  static void run(Activity c) {
    say("batch", () -> {
      Told t = new Told(c);
      t.setText("some");
      t.told.setLength(0);
      InputConnection in = t.onCreateInputConnection(new EditorInfo());
      String out = in.beginBatchEdit() + " " + in.beginBatchEdit() + " " + in.endBatchEdit() + " " + in.endBatchEdit() + " " + in.endBatchEdit() + t.told;
      t.told.setLength(0);
      t.beginBatchEdit();
      t.endBatchEdit();
      TextView plain = new TextView(c);
      plain.beginBatchEdit();
      plain.endBatchEdit();
      return out + t.told;
    });
    say("important", () -> {
      StringBuilder out = new StringBuilder();
      View named = new View(c), pane = new View(c), touched = new View(c);
      named.setContentDescription("name");
      pane.setAccessibilityPaneTitle("pane");
      touched.setOnTouchListener((v, e) -> false);
      for (View v : new View[] {new View(c), new TextView(c), new ImageView(c), new ProgressBar(c), new LinearLayout(c), new RadioGroup(c), new ListView(c), named, pane, touched})
        out.append(v.getImportantForAccessibility()).append(v.isImportantForAccessibility() ? "y " : "n ");
      FrameLayout hides = new FrameLayout(c);
      hides.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
      TextView in = new TextView(c);
      hides.addView(in);
      return out.append(in.isImportantForAccessibility()).toString();
    });
    say("transient", () -> {
      List<String> told = new ArrayList<>();
      LinearLayout top = new LinearLayout(c) { @Override public void childHasTransientStateChanged(View v, boolean on) { told.add(v.getTag() + "" + on); super.childHasTransientStateChanged(v, on); } };
      LinearLayout mid = new LinearLayout(c);
      mid.setTag("mid");
      View a = new View(c), b = new View(c);
      mid.addView(a); mid.addView(b); top.addView(mid);
      a.setHasTransientState(true); b.setHasTransientState(true); a.setHasTransientState(false); b.setHasTransientState(false);
      return told;
    });
    say("cache", () -> {
      View v = new View(c);
      v.layout(0, 0, 4, 4);
      boolean none = v.getDrawingCache() == null;
      v.setDrawingCacheBackgroundColor(0xff0000ff);
      v.buildDrawingCache();
      Bitmap b = v.getDrawingCache();
      String out = none + " " + Integer.toHexString(b.getPixel(1, 1)) + " " + Integer.toHexString(v.getDrawingCacheBackgroundColor());
      v.destroyDrawingCache();
      return out + " " + (v.getDrawingCache() == null);
    });
    say("feature.unasked", () -> { new Dialog(c).getWindow().setFeatureDrawable(Window.FEATURE_LEFT_ICON, null); return "taken"; });
  }

  static void steps(Main c, ArrayDeque<Runnable> steps) {
    LinearLayout[] in = new LinearLayout[1];
    steps.add(() -> {
      LinearLayout l = in[0] = new LinearLayout(c);
      l.setOrientation(LinearLayout.VERTICAL);
      LinearLayout quiet = new LinearLayout(c);
      View loud = new View(c), hidden = new View(c), blank = new View(c);
      loud.setContentDescription("loud"); hidden.setContentDescription("hidden");
      hidden.setVisibility(View.INVISIBLE);
      TextView last = new TextView(c);
      last.setText("last");
      quiet.addView(blank, 20, 20); quiet.addView(loud, 20, 20); quiet.addView(hidden, 20, 20); quiet.addView(last, 60, 60);
      l.addView(quiet);
      ListView list = new ListView(c);
      String[] rows = new String[40];
      for (int i = 0; i < 40; i++) rows[i] = (i % 2 == 0 ? "even" : "odd") + i;
      list.setAdapter(new ArrayAdapter<>(c, android.R.layout.simple_list_item_1, rows));
      list.setTextFilterEnabled(true);
      l.addView(list, 400, 600);
      c.root.removeAllViews();
      c.root.addView(l);
      list.requestFocusFromTouch();
    });
    steps.add(() -> {
      say("children.read", () -> {
        ArrayList<View> found = new ArrayList<>();
        in[0].addChildrenForAccessibility(found);
        StringBuilder out = new StringBuilder();
        for (View v : found) out.append(v instanceof TextView ? ((TextView) v).getText() : v instanceof ListView ? "list" : v.getContentDescription()).append(' ');
        AccessibilityNodeInfo info = in[0].createAccessibilityNodeInfo();
        return out.toString() + info.getChildCount() + ((View) in[0].getChildAt(0)).createAccessibilityNodeInfo().getChildCount();
      });
      say("bar.stepped", () -> {
        ListView list = (ListView) in[0].getChildAt(1);
        Bars b = new Bars(c, list);
        list.setSmoothScrollbarEnabled(false);
        return list.isSmoothScrollbarEnabled() + " " + b.at();
      });
      say("filter", () -> {
        ListView list = (ListView) in[0].getChildAt(1);
        boolean before = list.hasTextFilter();
        list.setFilterText("odd1");
        return before + " " + list.hasTextFilter() + " " + list.getTextFilter() + " " + list.isTextFilterEnabled();
      });
    });
    steps.add(() -> {
      ListView list = (ListView) in[0].getChildAt(1);
      say("filter.rows", () -> list.getCount() + " " + list.getAdapter().getItem(0));
      say("filter.key", () -> list.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_1)) + " " + list.getTextFilter());
    });
    steps.add(() -> {
      ListView list = (ListView) in[0].getChildAt(1);
      say("filter.typed", () -> list.getCount() + " " + list.getAdapter().getItem(0));
      list.clearTextFilter();
    });
    Dialog[] d = new Dialog[1];
    steps.add(() -> {
      ListView list = (ListView) in[0].getChildAt(1);
      say("filter.cleared", () -> list.getCount() + " " + list.hasTextFilter());
      d[0] = new Dialog(c);
      d[0].requestWindowFeature(Window.FEATURE_LEFT_ICON);
      d[0].setTitle("Named");
      d[0].setContentView(new TextView(c));
      d[0].setFeatureDrawable(Window.FEATURE_LEFT_ICON, new ColorDrawable(0xffff0000));
      d[0].getWindow().setTitleColor(0xff00ff00);
      d[0].show();
    });
    steps.add(() -> {
      say("dialog.icon", () -> {
        TextView t = d[0].findViewById(android.R.id.title);
        android.view.ViewGroup row = (android.view.ViewGroup) t.getParent();
        View icon = row.getChildAt(0);
        return Integer.toHexString(t.getCurrentTextColor()) + " " + icon.getWidth() + "x" + icon.getHeight() + " " + icon.getVisibility() + " " + WindowFacts.on(t).equals(WindowFacts.on(icon)) + " " + (t.getLeft() - icon.getRight()) + " " + icon.getLeft();
      });
      d[0].dismiss();
      LinearLayout l = in[0] = new LinearLayout(c);
      l.setLayoutTransition(new android.animation.LayoutTransition());
      l.getLayoutTransition().setDuration(1000);  // long enough for a few frames on a slow machine
      l.setOrientation(LinearLayout.VERTICAL);
      l.addView(new View(c), 100, 100);
      FrameLayout around = new FrameLayout(c);
      around.addView(l, -2, -2);
      c.root.removeAllViews();
      c.root.addView(around, new FrameLayout.LayoutParams(-2, -2));
    });
    // The group around one that animates its changes grows with it.
    int[] seen = {0};
    steps.add(() -> {
      View around = (View) in[0].getParent();
      around.getViewTreeObserver().addOnPreDrawListener(() -> { if (around.getHeight() > 100 && around.getHeight() < 200) seen[0]++; return true; });
      in[0].addView(new View(c), 100, 100);
    });
    for (int i = 0; i < 5; i++) steps.add(() -> {});
    steps.add(() -> say("grow.around", () -> (seen[0] > 2) + " " + ((View) in[0].getParent()).getHeight()));
    ListView[] fast = new ListView[1];
    steps.add(() -> {
      ListView list = fast[0] = new ListView(c);
      c.root.removeAllViews();
      c.root.addView(list, new FrameLayout.LayoutParams(500, 900));
      list.setAdapter(new Named(c));
      list.setFastScrollEnabled(true);
    });
    steps.add(() -> {
      ListView list = fast[0];
      say("handle", () -> list.isFastScrollEnabled() + " " + list.isFastScrollAlwaysVisible() + " " + list.getVerticalScrollbarWidth());
      pull(list, MotionEvent.ACTION_DOWN, 490, 60);
      pull(list, MotionEvent.ACTION_MOVE, 490, 450);
    });
    steps.add(() -> { say("handle.middle", () -> fast[0].getFirstVisiblePosition() + " " + fast[0].getChildAt(0).getTop()); pull(fast[0], MotionEvent.ACTION_MOVE, 490, 640); });
    steps.add(() -> { say("handle.section", () -> fast[0].getFirstVisiblePosition()); pull(fast[0], MotionEvent.ACTION_UP, 490, 640); });
    steps.add(() -> fast[0].smoothScrollToPositionFromTop(30, 25, 100));
    int[] looks = {0};
    steps.add(new Runnable() { // on a busy machine a scroll of 100 ms can take longer than a step
      @Override public void run() {
        View row = fast[0].getChildAt(30 - fast[0].getFirstVisiblePosition());
        if ((row == null || row.getTop() != 25) && looks[0]++ < 20) steps.addFirst(this);
      }
    });
    steps.add(() -> { say("glide", () -> fast[0].getFirstVisiblePosition() + " " + fast[0].getChildAt(30 - fast[0].getFirstVisiblePosition()).getTop()); fast[0].smoothScrollToPosition(31); });
    steps.add(() -> say("glide.near", () -> fast[0].getFirstVisiblePosition()));
  }
  static void pull(View v, int action, float x, float y) {
    long now = android.os.SystemClock.uptimeMillis();
    MotionEvent e = MotionEvent.obtain(now, now, action, x, y, 0);
    v.dispatchTouchEvent(e);
    e.recycle();
  }

  /** Two hundred rows in sections of unequal length, one of them empty. */
  static final class Named extends ArrayAdapter<String> implements android.widget.SectionIndexer {
    private static final int[] START = {0, 10, 100, 100, 160};
    Named(Activity c) { super(c, android.R.layout.simple_list_item_1); for (int i = 0; i < 200; i++) add("row " + i); }
    @Override public Object[] getSections() { return new String[] {"A", "Bee", "C", "D", "E"}; }
    @Override public int getPositionForSection(int s) { return START[Math.min(s, 4)]; }
    @Override public int getSectionForPosition(int p) { int s = 4; while (START[s] > p) s--; return s; }
  }

  /** What the scrollbar of a list is drawn from. */
  static final class Bars extends ListView {
    Bars(Activity c, ListView like) {
      super(c);
      setAdapter(like.getAdapter());
      setSmoothScrollbarEnabled(false);
      measure(MeasureSpec.makeMeasureSpec(400, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(600, MeasureSpec.EXACTLY));
      layout(0, 0, 400, 600);
    }
    String at() { return computeVerticalScrollExtent() + "/" + computeVerticalScrollRange() + " at " + computeVerticalScrollOffset(); }
  }
}
