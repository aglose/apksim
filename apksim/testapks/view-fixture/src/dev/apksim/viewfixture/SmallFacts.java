package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.Activity;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.text.SpannableString;
import android.text.TextDirectionHeuristics;
import android.text.style.URLSpan;
import android.text.util.Linkify;
import android.transition.Fade;
import android.transition.Transition;
import android.transition.TransitionListenerAdapter;
import android.view.TouchDelegate;
import android.view.View;
import android.view.View.MeasureSpec;
import android.view.ViewConfiguration;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.FrameLayout;
import android.widget.PopupWindow;
import android.widget.ScrollView;
import android.widget.TableLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Pattern;

/** Smaller parts of the view classes. */
final class SmallFacts {
  static void run(Activity c) {
    // A table is measured again without being asked to lay out again, as inside a window that changes its height.
    say("table.again", () -> {
      TableLayout t = (TableLayout) c.getLayoutInflater().inflate(R.layout.table_weights, null);
      t.setStretchAllColumns(true);
      int w = MeasureSpec.makeMeasureSpec(800, MeasureSpec.EXACTLY), low = MeasureSpec.makeMeasureSpec(600, MeasureSpec.AT_MOST);
      for (int h : new int[] {500, 700, 600, 600}) {
        t.measure(w, h == 600 ? low : MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY));
        t.measure(w, MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY));
        t.measure(w, MeasureSpec.makeMeasureSpec(h, MeasureSpec.AT_MOST));
        t.layout(0, 0, 800, t.getMeasuredHeight());
      }
      return Facts.tree(t);
    });
    // What a context with a theme over another's inflates with.
    say("inflater.wrapped", () -> {
      android.view.ContextThemeWrapper base = new android.view.ContextThemeWrapper(c, 0), over = new android.view.ContextThemeWrapper(base, 0);
      android.view.LayoutInflater own = android.view.LayoutInflater.from(base);
      own.setFactory((name, x, a) -> name.equals("TextView") ? new android.widget.EditText(x) : null);
      android.view.LayoutInflater next = android.view.LayoutInflater.from(over);
      return (own == android.view.LayoutInflater.from(c)) + " " + (next == own) + " " + (next.getFactory() == own.getFactory()) + " " + (next.getContext() == over)
          + " " + (android.view.LayoutInflater.from(new android.content.ContextWrapper(base)) == own)
          + " " + next.inflate(android.R.layout.simple_list_item_1, null).getClass().getSimpleName();
    });
    // New text in a view that has a size: whether its layout is there at once, and whether it asks to be laid out again.
    say("text.again", () -> {
      StringBuilder out = new StringBuilder();
      for (int kind = 0; kind < 4; kind++) {
        TextView t = kind == 3 ? new android.widget.EditText(c) : new TextView(c);
        t.setLayoutParams(new FrameLayout.LayoutParams(kind == 1 ? -2 : 300, kind == 2 ? 400 : -2));
        FrameLayout f = new FrameLayout(c);
        f.addView(t);
        for (String s : new String[] {"one", "two", "two\nlines", "2\n3"}) {
          t.setText(s);
          out.append(t.getLayout() == null ? "-" : t.getLayout().getLineCount()).append(t.isLayoutRequested() ? "r " : ". ");
          f.measure(MeasureSpec.makeMeasureSpec(600, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(600, MeasureSpec.EXACTLY));
          f.layout(0, 0, 600, 600);
        }
        if (kind == 3) {
          t.append("\nmore");
          out.append(t.getLayout().getLineCount()).append(t.isLayoutRequested() ? "r" : ".");
        }
        out.append("| ");
      }
      return out.toString();
    });
    Pattern tag = Pattern.compile("[#A-Za-z:/]*x[0-9]+");
    say("linkify.schemes", () -> {
      SpannableString s = new SpannableString("x1 MAP:x22 web://x333 #x4");
      boolean any = Linkify.addLinks(s, tag, "geo:", new String[] {"map:", "WEB://"}, (t, from, to) -> to - from > 2, (m, url) -> url.replace("#", ""));
      return any + links(s);
    });
    say("linkify.factory", () -> {
      final class Own extends URLSpan { Own(String url) { super(url + "!"); } }
      SpannableString s = new SpannableString("see https://example.org or x22");
      boolean web = Linkify.addLinks(s, Linkify.WEB_URLS, Own::new);
      String first = links(s);
      return web + first + Linkify.addLinks(s, tag, null, null, null, null, Own::new) + links(s);
    });
    say("linkify.view", () -> {
      TextView t = new TextView(c);
      t.setText("call x55");
      Linkify.addLinks(t, tag, "tel:", null, null);
      return links((android.text.Spanned) t.getText()) + (t.getMovementMethod() != null);
    });
    say("linkify.filters", () -> {
      java.util.regex.Matcher m = Pattern.compile("([+])([0-9-]+)").matcher("+12-3");
      m.find();
      return "" + Linkify.sUrlMatchFilter.acceptMatch("a@b.org", 2, 7) + Linkify.sUrlMatchFilter.acceptMatch("b.org", 0, 5)
          + Linkify.sPhoneNumberMatchFilter.acceptMatch("12-34", 0, 5) + Linkify.sPhoneNumberMatchFilter.acceptMatch("12-345", 0, 6)
          + Linkify.sPhoneNumberTransformFilter.transformUrl(m, "+12-3");
    });
    say("text.direction", () -> {
      TextView t = new TextView(c);
      StringBuilder out = new StringBuilder();
      for (int way : new int[] {View.TEXT_DIRECTION_FIRST_STRONG, View.TEXT_DIRECTION_ANY_RTL, View.TEXT_DIRECTION_LTR, View.TEXT_DIRECTION_RTL, View.TEXT_DIRECTION_LOCALE, View.TEXT_DIRECTION_FIRST_STRONG_RTL}) { t.setTextDirection(way); out.append(way(t)).append(' '); }
      t.setInputType(android.text.InputType.TYPE_CLASS_PHONE);
      out.append(way(t)).append(' ');
      t.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
      return out.append(way(t));
    });
    say("text.classifier", () -> new TextView(c).getTextClassifier() != null);
    say("scroll.delta", () -> {
      final class Own extends ScrollView {
        Own() { super(c); }
        int by(int top, int bottom) { return computeScrollDeltaToGetChildRectOnScreen(new Rect(0, top, 10, bottom)); }
      }
      Own s = new Own();
      s.addView(new View(c), new FrameLayout.LayoutParams(100, 1000));
      s.getChildAt(0).setMinimumHeight(1000);
      s.measure(MeasureSpec.makeMeasureSpec(100, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(300, MeasureSpec.EXACTLY));
      s.layout(0, 0, 100, 300);
      return s.by(50, 90) + " " + s.by(400, 450) + " " + s.by(400, 900) + " " + s.by(980, 1000);
    });
    say("touch.delegates", () -> {
      TextView t = new TextView(c);
      t.setText("target");
      AccessibilityNodeInfo.TouchDelegateInfo info = new TouchDelegate(new Rect(1, 2, 30, 40), t).getTouchDelegateInfo();
      return info.getRegionCount() + " " + info.getRegionAt(0).getBounds() + " " + info.getTargetForRegion(info.getRegionAt(0));
    });
    say("configuration.told", () -> {
      List<String> told = new ArrayList<>();
      FrameLayout f = new FrameLayout(c);
      f.addView(told(c, told, "a"));
      FrameLayout in = new FrameLayout(c);
      in.addView(told(c, told, "b"));
      f.addView(in);
      f.dispatchConfigurationChanged(c.getResources().getConfiguration());
      return told;
    });
    say("configuration.slops", () -> ViewConfiguration.get(c).getScaledHandwritingGestureLineMargin() + " " + ViewConfiguration.getZoomControlsTimeout());
  }

  private static View told(Activity c, List<String> told, String name) {
    return new View(c) { @Override protected void onConfigurationChanged(Configuration now) { told.add(name); } };
  }
  private static String links(android.text.Spanned s) {
    StringBuilder out = new StringBuilder();
    for (URLSpan u : s.getSpans(0, s.length(), URLSpan.class)) out.append(' ').append(s.getSpanStart(u)).append('-').append(s.getSpanEnd(u)).append(u.getURL());
    return out + " ";
  }
  private static String way(TextView t) {
    Object h = t.getTextDirectionHeuristic();
    return h == TextDirectionHeuristics.LTR ? "ltr" : h == TextDirectionHeuristics.RTL ? "rtl" : h == TextDirectionHeuristics.LOCALE ? "locale" : h == TextDirectionHeuristics.ANYRTL_LTR ? "any"
        : h == TextDirectionHeuristics.FIRSTSTRONG_LTR ? "strong" : h == TextDirectionHeuristics.FIRSTSTRONG_RTL ? "strongrtl" : "other";
  }

  /** What an app does to the action bar's own toolbar stays when the bar changes something else. */
  private static void bar(Main c) {
    say("actionbar.toolbar", () -> {
      android.widget.Toolbar bar = c.findViewById(c.getResources().getIdentifier("action_bar", "id", "android"));
      bar.setNavigationIcon(android.R.drawable.ic_menu_search);
      c.getActionBar().setTitle("Other");
      String out = bar.getTitle() + " " + (bar.getNavigationIcon() != null) + (bar.getLogo() != null);
      c.getActionBar().setDisplayHomeAsUpEnabled(true);
      out += " " + bar.getNavigationContentDescription();
      c.getActionBar().setDisplayHomeAsUpEnabled(false);
      out += " " + (bar.getNavigationIcon() != null);
      c.getActionBar().setIcon(android.R.drawable.ic_menu_search);
      out += " " + (bar.getLogo() != null);
      c.getActionBar().setDisplayShowHomeEnabled(true);
      out += " " + (bar.getLogo() != null);
      c.getActionBar().setDisplayShowHomeEnabled(false);
      return out + " " + (bar.getLogo() != null);
    });
  }

  /** A popup's own transitions run on its content, and the window stays until the last one is over. */
  static void live(Main c, Runnable then) {
    bar(c);
    List<String> log = new ArrayList<>();
    // An app for Android 15 cannot take its window back from behind the bars.
    View content = c.findViewById(android.R.id.content);
    int tall = content.getHeight();
    c.getWindow().setDecorFitsSystemWindows(true);
    // A field that is never shown has its layout by the frame after its cursor moves, twice over.
    android.widget.EditText hidden = new android.widget.EditText(c);
    hidden.setVisibility(View.GONE);
    c.root.addView(hidden, new FrameLayout.LayoutParams(-1, -1));
    StringBuilder lines = new StringBuilder();
    Runnable twice = () -> { hidden.setText("a\nb"); hidden.setSelection(lines.length() == 0 ? 3 : 0); lines.append(hidden.getLayout() != null).append(' '); };
    twice.run();
    TextView t = new TextView(c);
    t.setText("popup");
    PopupWindow p = new PopupWindow(t, 200, 100);
    p.setEnterTransition(fade("in", log));
    p.setExitTransition(fade("out", log));
    p.setOnDismissListener(() -> log.add("dismissed"));
    p.showAtLocation(c.root, android.view.Gravity.CENTER, 0, 0);
    c.root.postDelayed(() -> {
      lines.append(hidden.getLayout() != null).append(' ');
      twice.run();
      log.add("shown" + t.isShown());
      p.dismiss();
      log.add("" + p.isShowing() + t.isAttachedToWindow());
      c.root.postDelayed(() -> { lines.append(hidden.getLayout() != null); c.root.removeView(hidden); say("window.edges", () -> tall + " " + content.getHeight()); say("text.hidden", () -> lines); say("popup.transitions", () -> log + " " + t.isAttachedToWindow()); then.run(); }, 700);
    }, 700);
  }
  private static Transition fade(String name, List<String> log) {
    Transition f = new Fade().setDuration(150);
    f.addListener(new TransitionListenerAdapter() {
      @Override public void onTransitionStart(Transition x) { log.add(name); }
      @Override public void onTransitionEnd(Transition x) { log.add(name + "end"); }
    });
    return f;
  }

  /** A field that says what is selected in it. */
  static View select(Activity c) {
    android.widget.LinearLayout all = new android.widget.LinearLayout(c);
    all.setOrientation(android.widget.LinearLayout.VERTICAL);
    all.setPadding(20, 400, 20, 0);
    TextView said = new TextView(c);
    android.widget.EditText field = new android.widget.EditText(c) {
      @Override protected void onSelectionChanged(int from, int to) { super.onSelectionChanged(from, to); if (said != null) said.setText("selected " + from + "-" + to); }
    };
    field.setText("The quick brown fox jumps over the lazy dog and runs away from it");
    all.addView(field, -1, -2);
    all.addView(said, -1, -2);
    return all;
  }

  /** Turns the app dark at a tap, and counts what its views are told of it. */
  static View view(Activity c) {
    TextView t = new TextView(c) {
      @Override protected void onConfigurationChanged(Configuration now) {
        super.onConfigurationChanged(now);
        append(" told" + (now.uiMode & Configuration.UI_MODE_NIGHT_MASK));
      }
    };
    t.setText("waiting");
    t.setPadding(0, 200, 0, 0);
    t.setOnClickListener(v -> c.getSystemService(android.app.UiModeManager.class).setApplicationNightMode(android.app.UiModeManager.MODE_NIGHT_YES));
    return t;
  }
}
