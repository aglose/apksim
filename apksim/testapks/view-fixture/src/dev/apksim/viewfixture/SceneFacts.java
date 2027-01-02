package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ObjectAnimator;
import android.animation.PointFEvaluator;
import android.app.Activity;
import android.content.ClipData;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.os.Handler;
import android.os.LocaleList;
import android.os.Looper;
import android.transition.*;
import android.util.Property;
import android.view.*;
import android.view.textclassifier.*;
import android.widget.*;
import java.util.ArrayList;
import java.util.List;
import org.xmlpull.v1.XmlPullParser;

/** Transitions, drag and drop, reveals, magnifiers, tabs, remote views and the other things that move or show views. */
final class SceneFacts {
  private static String points(Path p) {
    PathMeasure m = new PathMeasure(p, false);
    float[] at = new float[2];
    StringBuilder s = new StringBuilder();
    for (int i = 0; i <= 4; i++) { m.getPosTan(m.getLength() * i / 4, at, null); s.append(Math.round(at[0] / 4)).append(',').append(Math.round(at[1] / 4)).append(' '); }
    return s.toString().trim();
  }

  static void run(Activity c) {
    say("arc.long", () -> points(new ArcMotion().getPath(0, 0, 200, 100)));
    say("arc.tall", () -> points(new ArcMotion().getPath(60, 300, 0, 0)));
    say("arc.flat", () -> { ArcMotion a = new ArcMotion(); a.setMinimumHorizontalAngle(30); a.setMinimumVerticalAngle(40); a.setMaximumAngle(50); return points(a.getPath(0, 0, 200, 5)) + " " + a.getMaximumAngle(); });
    say("arc.pattern", () -> { Path p = new Path(); p.moveTo(10, 10); p.lineTo(20, 0); p.lineTo(30, 10); return points(new PatternPathMotion(p).getPath(0, 0, 0, 80)); });
    say("transition.xml", () -> {
      TransitionSet s = (TransitionSet) TransitionInflater.from(c).inflateTransition(R.transition.both);
      Fade f = (Fade) s.getTransitionAt(0);
      Slide e = (Slide) s.getTransitionAt(2);
      return s.getOrdering() + " " + s.getDuration() + " " + s.getTransitionCount() + " " + f.getMode() + " " + f.getStartDelay() + f.getDuration() + " " + s.getTransitionAt(1).getInterpolator().getClass().getSimpleName()
          + " " + ((ArcMotion) s.getTransitionAt(1).getPathMotion()).getMaximumAngle() + " " + e.getSlideEdge() + e.getTargetTypes() + e.getTargets();
    });
    say("transition.targets", () -> {
      Fade f = new Fade();
      View a = new View(c), b = new TextView(c);
      a.setId(7);
      b.setTransitionName("n");
      f.addTarget(7).addTarget("n").addTarget(a).addTarget(Button.class).excludeTarget(TextView.class, true);
      String s = f.getTargetIds() + "" + f.getTargetNames() + f.getTargets().size() + f.getTargetTypes();
      f.removeTarget("n").removeTarget(a).removeTarget(7);
      return s + f.getTargetIds() + f.getTargets() + b.getTransitionName();
    });
    say("transition.defaults", () -> { AutoTransition a = new AutoTransition(); return a.getOrdering() + " " + a.getTransitionCount() + a.getDuration() + a.getStartDelay() + a.getInterpolator() + a.getTransitionAt(2).getClass().getSimpleName(); });
    say("delegate", () -> {
      FrameLayout f = new FrameLayout(c);
      Button b = new Button(c);
      f.addView(b, 40, 40);
      f.measure(200 | 1 << 30, 200 | 1 << 30);
      f.layout(0, 0, 200, 200);
      List<String> got = new ArrayList<>();
      b.setOnTouchListener((v, e) -> { got.add(e.getAction() + "@" + Math.round(e.getX()) + "," + Math.round(e.getY())); return true; });
      f.setTouchDelegate(new TouchDelegate(new Rect(100, 100, 150, 150), b));
      for (float[] p : new float[][] {{0, 120, 120}, {2, 155, 120}, {2, 195, 120}, {1, 120, 120}, {0, 80, 80}, {1, 80, 80}}) {
        MotionEvent e = MotionEvent.obtain(0, 0, (int) p[0], p[1], p[2], 0);
        f.onTouchEvent(e);
        e.recycle();
      }
      return got;
    });
    say("classifier", () -> {
      TextClassifier t = c.getSystemService(TextClassificationManager.class).getTextClassifier();
      TextClassification x = t.classifyText("see example.org now", 4, 15, LocaleList.getDefault());
      TextSelection s = t.suggestSelection(new TextSelection.Request.Builder("see example.org now", 6, 7).build());
      return x.getEntityCount() + " " + x.getActions() + x.getText() + " " + s.getSelectionStartIndex() + "-" + s.getSelectionEndIndex() + " " + t.isDestroyed();
    });
    say("classification", () -> {
      TextClassification x = new TextClassification.Builder().setText("a").setEntityType("url", .3f).setEntityType("email", .9f).setEntityType("phone", 0).build();
      return x.getEntityCount() + x.getEntity(0) + x.getConfidenceScore("url") + x.getConfidenceScore("none");
    });
    say("remote", () -> {
      RemoteViews r = new RemoteViews(c.getPackageName(), R.layout.row_remote);
      r.setTextViewText(android.R.id.text1, "Name");
      r.setTextColor(android.R.id.text1, Color.RED);
      r.setProgressBar(android.R.id.progress, 50, 20, false);
      r.setInt(android.R.id.text1, "setMaxLines", 2);
      r.setViewPadding(android.R.id.text1, 1, 2, 3, 4);
      View v = r.apply(c, new FrameLayout(c));
      TextView t = v.findViewById(android.R.id.text1);
      ProgressBar p = v.findViewById(android.R.id.progress);
      String s = t.getText() + " " + Integer.toHexString(t.getCurrentTextColor()) + " " + p.getProgress() + "/" + p.getMax() + " " + t.getMaxLines() + t.getPaddingBottom();
      RemoteViews next = new RemoteViews(c.getPackageName(), R.layout.row_remote);
      next.setTextViewText(android.R.id.text1, "Again");
      next.reapply(c, v);
      return s + " " + t.getText() + r.getLayoutId() / (1 << 24);
    });
    say("remote.wrong", () -> {
      RemoteViews r = new RemoteViews(c.getPackageName(), R.layout.row_remote);
      r.setInt(android.R.id.text1, "setNothing", 2);
      return r.apply(c, new FrameLayout(c));
    });
    say("alphabet", () -> {
      android.database.MatrixCursor m = new android.database.MatrixCursor(new String[] {"_id", "name"});
      for (String s : new String[] {"apple", "bean", "Beet", "cherry", "fig"}) m.addRow(new Object[] {1, s});
      AlphabetIndexer a = new AlphabetIndexer(m, 1, " ABCDEF");
      return a.getPositionForSection(2) + "" + a.getPositionForSection(4) + a.getPositionForSection(6) + " " + a.getSectionForPosition(2) + a.getSectionForPosition(4) + a.getSections().length;
    });
    say("xml.text", () -> {
      XmlPullParser p = c.getResources().getXml(R.xml.notes);
      StringBuilder s = new StringBuilder();
      for (int t = p.getEventType(); t != XmlPullParser.END_DOCUMENT; t = p.next()) {
        s.append(t).append(p.getDepth());
        if (t == XmlPullParser.TEXT) s.append('"').append(p.getText()).append('"'); else if (t != XmlPullParser.START_DOCUMENT) s.append(p.getName());
        s.append(' ');
      }
      return s;
    });
    say("xml.nextText", () -> { XmlPullParser p = c.getResources().getXml(R.xml.notes); while (p.next() != XmlPullParser.START_TAG || !p.getName().equals("note")) {} String a = p.getAttributeValue(null, "id") + p.nextText(); p.nextTag(); return a + "|" + p.nextText() + "|" + p.getEventType() + p.isEmptyElementTag(); });
    say("xml.require", () -> { XmlPullParser p = c.getResources().getXml(R.xml.notes); p.nextTag(); return p.getName(); });
    say("animator.object.path", () -> {
      Path p = new Path();
      p.lineTo(100, 0);
      PointF[] at = {null};
      ObjectAnimator a = ObjectAnimator.ofObject(at, new Property<PointF[], PointF>(PointF.class, "at") {
        @Override public PointF get(PointF[] v) { return v[0]; }
        @Override public void set(PointF[] v, PointF to) { v[0] = new PointF(to.x, to.y); }
      }, null, p);
      a.setInterpolator(null);
      a.setCurrentFraction(.25f);
      return at[0].x + "," + at[0].y;
    });
    say("clock", () -> { AnalogClock a = new AnalogClock(c); a.measure(0, 0); return a.getMeasuredWidth() + "x" + a.getMeasuredHeight() + a.getTimeZone(); });
    say("zoom", () -> { ZoomControls z = new ZoomControls(c); z.measure(0, 0); return z.getMeasuredWidth() + "x" + z.getMeasuredHeight() + z.getChildCount(); });
    say("drag.detached", () -> { View v = new View(c); v.layout(0, 0, 10, 10); return v.startDragAndDrop(ClipData.newPlainText("a", "b"), new View.DragShadowBuilder(v), null, 0); });
  }

  static TabHost tabs(Activity c) {
    TabHost h = new TabHost(c, null);
    h.setId(android.R.id.tabhost);
    LinearLayout in = new LinearLayout(c);
    in.setOrientation(LinearLayout.VERTICAL);
    TabWidget w = new TabWidget(c);
    w.setId(android.R.id.tabs);
    FrameLayout f = new FrameLayout(c);
    f.setId(android.R.id.tabcontent);
    in.addView(w, -1, -2);
    in.addView(f, -1, -1);
    h.addView(in);
    h.setup();
    for (String s : new String[] {"One", "Two", "Three words"}) h.addTab(h.newTabSpec(s).setIndicator(s).setContent(tag -> { TextView t = new TextView(c); t.setText("content of " + tag); return t; }));
    return h;
  }

  /** What needs a window and time. */
  static void live(Main c, Runnable then) {
    c.root.removeAllViews();
    List<String> order = new ArrayList<>();
    FrameLayout early = new FrameLayout(c);
    early.post(() -> order.add("posted " + early.isAttachedToWindow() + early.getWidth()));
    Runnable gone = () -> order.add("removed");
    early.post(gone);
    early.removeCallbacks(gone);
    order.add("handler " + early.getHandler());
    TabHost tabs = tabs(c);
    tabs.setOnTabChangedListener(t -> order.add(t));
    LinearLayout all = new LinearLayout(c);
    all.setOrientation(LinearLayout.VERTICAL);
    all.addView(early, 60, 10);
    all.addView(tabs, -1, 300);
    FrameLayout scene = new FrameLayout(c);
    scene.setBackgroundColor(Color.WHITE);
    View box = new View(c), leaving = new View(c);
    box.setBackgroundColor(Color.BLUE);
    leaving.setBackgroundColor(Color.RED);
    scene.addView(box, new FrameLayout.LayoutParams(20, 20));
    scene.addView(leaving, new FrameLayout.LayoutParams(20, 20, Gravity.BOTTOM));
    all.addView(scene, 200, 100);
    c.root.addView(all, -1, -1);
    c.root.postDelayed(() -> {
      say("post.early", () -> order + " " + (early.getHandler() != null));
      order.clear();
      say("tabs", () -> Facts.tree(tabs) + " " + tabs.getCurrentTabTag() + tabs.getTabWidget().getChildTabViewAt(0).isSelected());
      say("tabs.next", () -> { tabs.getTabWidget().getChildTabViewAt(1).performClick(); return tabs.getCurrentTab() + ((TextView) tabs.getCurrentView()).getText().toString() + tabs.getTabContentView().getChildCount() + tabs.getTabContentView().getChildAt(0).getVisibility() + order; });
      reveal(c, scene, box, leaving, then);
    }, 300);
  }
  private static void reveal(Main c, FrameLayout scene, View box, View leaving, Runnable then) {
    Handler h = new Handler(Looper.getMainLooper());
    say("reveal.detached", () -> { ViewAnimationUtils.createCircularReveal(new View(c), 1, 1, 0, 9).start(); return "ran"; });
    Animator a = ViewAnimationUtils.createCircularReveal(scene, 100, 50, 20, 20.5f);
    a.setDuration(1500);
    a.start();
    int[] at = new int[2];
    scene.getLocationInWindow(at);
    Rect where = new Rect(at[0], at[1], at[0] + 200, at[1] + 100);
    pixels(c, h, where, 300, "reveal", new int[][] {{100, 50}, {100, 35}, {60, 50}, {2, 2}}, () -> {
      a.end();
      magnify(c, scene);
      pixels(c, h, where, 200, "reveal.over", new int[][] {{60, 50}, {2, 2}, {2, 95}}, () -> change(c, h, scene, box, leaving, where, then));
    });
  }
  private static void magnify(Main c, FrameLayout scene) {
    say("magnifier", () -> {
      Magnifier m = new Magnifier.Builder(scene).setSize(80, 40).setInitialZoom(2).setDefaultSourceToMagnifierOffset(10, 60).build();
      String s = m.getWidth() + "x" + m.getHeight() + " " + m.getSourceWidth() + "x" + m.getSourceHeight() + " " + m.getZoom() + m.getPosition();
      int[] at = new int[2];
      scene.getLocationOnScreen(at);
      m.show(100, 50);
      Point p = m.getPosition(), q = m.getSourcePosition();
      s += " " + (p.x - at[0]) + "," + (p.y - at[1]) + " " + (q.x - at[0]) + "," + (q.y - at[1]);
      m.show(0, 50);
      q = m.getSourcePosition();
      s += " " + (q.x - at[0]) + "," + (q.y - at[1]);
      m.dismiss();
      return s + m.getPosition();
    });
  }
  /** A move at an even speed, seen half way and after. */
  private static void change(Main c, Handler h, FrameLayout scene, View box, View leaving, Rect where, Runnable then) {
    TransitionSet set = new TransitionSet().addTransition(new ChangeBounds()).addTransition(new Slide(Gravity.LEFT)).addTransition(new Fade(Fade.IN));
    set.setDuration(1200).setInterpolator(x -> x == 0 || x == 1 ? x : .5f);
    List<String> told = new ArrayList<>();
    set.addListener(new Transition.TransitionListener() {
      @Override public void onTransitionStart(Transition t) { told.add("start"); }
      @Override public void onTransitionEnd(Transition t) { told.add("end"); }
      @Override public void onTransitionCancel(Transition t) { told.add("cancel"); }
      @Override public void onTransitionPause(Transition t) { told.add("pause"); }
      @Override public void onTransitionResume(Transition t) { told.add("resume"); }
    });
    TransitionManager.beginDelayedTransition(scene, set);
    box.setLayoutParams(new FrameLayout.LayoutParams(40, 40, Gravity.END));
    scene.removeView(leaving);
    View come = new View(c);
    come.setBackgroundColor(Color.BLACK);
    scene.addView(come, new FrameLayout.LayoutParams(20, 20, Gravity.BOTTOM | Gravity.END));
    say("scene.begun", () -> Facts.box(box) + told);
    pixels(c, h, where, 500, "scene.half", new int[][] {{5, 5}, {95, 15}, {190, 5}, {5, 90}, {190, 90}}, () -> {
      say("scene.half.views", () -> Facts.box(box) + " " + come.getAlpha() + come.getTransitionAlpha() + told);
      ended(h, told, 0, () -> pixels(c, h, where, 200, "scene.after", new int[][] {{5, 5}, {95, 15}, {190, 5}, {5, 90}, {190, 90}}, () -> {
        say("scene.after.views", () -> Facts.box(box) + " " + come.getTransitionAlpha() + told + box.getTranslationX());
        List<Object> noted = new ArrayList<>();
        Transition watch = new Transition() {
          @Override public void captureStartValues(TransitionValues v) { noted.add(v.view instanceof FrameLayout ? "scene" : v.view.getWidth()); v.values.put("n", 1); }
          @Override public void captureEndValues(TransitionValues v) { noted.add("end"); v.values.put("n", 2); }
          @Override public Animator createAnimator(ViewGroup root, TransitionValues start, TransitionValues end) { noted.add(start != null && end != null ? "both" : "one"); return null; }
        };
        TransitionManager.beginDelayedTransition(scene, new TransitionSet().addTransition(new ChangeBounds().setDuration(5000)).addTransition(watch.excludeTarget(come, true)));
        box.setLayoutParams(new FrameLayout.LayoutParams(40, 40));
        h.postDelayed(() -> {
          say("scene.cut", () -> { TransitionManager.endTransitions(scene); return Facts.box(box) + noted; });
          control(c, then);
        }, 200);
      }));
    });
  }
  /** Goes on once the transition has said that it ended (its views start after one another, so not after its duration), or after 10 s. */
  private static void ended(Handler h, List<String> told, int looks, Runnable then) {
    if (told.contains("end") || looks == 100) then.run();
    else h.postDelayed(() -> ended(h, told, looks + 1, then), 100);
  }
  private static void control(Main c, Runnable then) {
    List<String> told = new ArrayList<>();
    c.root.getWindowInsetsController().controlWindowInsetsAnimation(WindowInsets.Type.tappableElement(), -1, null, null, new WindowInsetsAnimationControlListener() {
      @Override public void onReady(WindowInsetsAnimationController i, int types) { told.add("ready"); }
      @Override public void onFinished(WindowInsetsAnimationController i) { told.add("finished"); }
      @Override public void onCancelled(WindowInsetsAnimationController i) { told.add("cancelled " + i); }
    });
    c.root.postDelayed(() -> { say("insets.control", () -> told); c.root.removeAllViews(); then.run(); }, 100);
  }
  /** The colors of some places on the screen after a while. */
  private static void pixels(Main c, Handler h, Rect where, int wait, String name, int[][] places, Runnable then) {
    h.postDelayed(() -> {
      Bitmap b = Bitmap.createBitmap(where.width(), where.height(), Bitmap.Config.ARGB_8888);
      PixelCopy.request(c.getWindow(), where, b, status -> {
        say(name, () -> { StringBuilder s = new StringBuilder().append(status); for (int[] p : places) s.append(' ').append(Integer.toHexString(b.getPixel(p[0], p[1]))); return s; });
        then.run();
      }, h);
    }, wait);
  }

  /** A screen to look at or to touch. */
  static View view(Activity c, String what) {
    LinearLayout all = new LinearLayout(c);
    all.setOrientation(LinearLayout.VERTICAL);
    all.setPadding(0, 160, 0, 0);
    all.setBackgroundColor(Color.WHITE);
    switch (what) {
      case "tabs": all.addView(tabs(c), -1, 400); all.addView(new ZoomControls(c)); all.addView(new AnalogClock(c)); all.addView(new DigitalClock(c)); break;
      case "video": { VideoView v = new VideoView(c); v.setMediaController(new MediaController(c)); v.setVideoPath("/nowhere.mp4"); v.start(); all.addView(v, 600, 400); break; }
      case "drag": {
        TextView from = new TextView(c), to = new TextView(c), log = new TextView(c);
        EditText edit = new EditText(c);
        from.setText("Drag me");
        from.setBackgroundColor(0xffffcc80);
        to.setText("Drop here");
        to.setBackgroundColor(0xff80cbc4);
        from.setOnLongClickListener(v -> v.startDragAndDrop(ClipData.newPlainText("label", "hello"), new View.DragShadowBuilder(v), "mine", 0));
        to.setOnDragListener((v, e) -> {
          if (e.getAction() != DragEvent.ACTION_DRAG_LOCATION) log.append(" " + e.getAction() + (e.getAction() == DragEvent.ACTION_DROP ? e.getClipData().getItemAt(0).getText() + "@" + Math.round(e.getX()) + "," + Math.round(e.getY()) : e.getAction() == DragEvent.ACTION_DRAG_ENDED ? "" + e.getResult() : "") + e.getLocalState());
          return true;
        });
        all.addView(from, 300, 120);
        all.addView(to, 400, 200);
        all.addView(edit, 600, 120);
        all.addView(log, -1, -2);
        break;
      }
      case "magnifier": {
        TextView t = new TextView(c);
        t.setText("The quick brown fox jumps over the lazy dog");
        t.setTextSize(20);
        all.addView(t, -1, 300);
        t.postDelayed(() -> { Magnifier m = new Magnifier.Builder(t).setSize(300, 120).setCornerRadius(60).setElevation(12).setInitialZoom(1.5f).setDefaultSourceToMagnifierOffset(0, 160).build(); m.show(200, 30); }, 200);
        break;
      }
      default: throw new IllegalArgumentException(what);
    }
    return all;
  }
}
