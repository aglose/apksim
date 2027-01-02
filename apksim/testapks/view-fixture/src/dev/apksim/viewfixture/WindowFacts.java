package dev.apksim.viewfixture;

import static dev.apksim.viewfixture.Facts.say;

import android.app.AlertDialog;
import android.app.Dialog;
import android.graphics.Rect;
import android.os.Build;
import android.os.Handler;
import android.view.*;
import android.widget.*;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

/** Facts about what is on the screen: each step looks at what the step before put there. */
final class WindowFacts {
  private static final ArrayDeque<Runnable> steps = new ArrayDeque<>();
  private static Handler handler;
  private static void next() { if (!steps.isEmpty()) handler.postDelayed(() -> { steps.poll().run(); next(); }, 250); }
  static String on(View v) { int[] a = new int[2]; v.getLocationOnScreen(a); return a[0] + "," + a[1] + " " + v.getWidth() + "x" + v.getHeight(); }

  static void run(Main c, Runnable done) {
    handler = new Handler(c.getMainLooper());
    c.root.removeAllViews();
    TextView anchor = new TextView(c);
    anchor.setText("anchor");
    c.root.addView(anchor, new FrameLayout.LayoutParams(200, 100, Gravity.CENTER));
    List<String> log = new ArrayList<>();
    steps.add(() -> {
      say("window.root", () -> on(c.root) + " " + on(c.getWindow().getDecorView()) + " " + (c.getActionBar() != null) + " " + (c.getActionBar() == null ? 0 : c.getActionBar().getHeight()));
      say("window.insets", () -> { WindowInsets w = c.root.getRootWindowInsets(); return w.getInsets(WindowInsets.Type.systemBars()) + " " + w.getInsets(WindowInsets.Type.ime()) + " " + w.isVisible(WindowInsets.Type.statusBars()) + " " + w.isVisible(WindowInsets.Type.ime()) + " " + w.getSystemWindowInsetTop() + " " + w.isRound(); });
      say("window.attributes", () -> { WindowManager.LayoutParams a = c.getWindow().getAttributes(); return a.width + " " + a.height + " " + a.type + " " + Integer.toHexString(a.flags) + " " + a.gravity + " " + Integer.toHexString(a.softInputMode) + " " + a.screenBrightness + " " + a.getTitle(); });
      say("window.metrics", () -> c.getWindowManager().getCurrentWindowMetrics().getBounds() + " " + c.getWindowManager().getMaximumWindowMetrics().getBounds());
      say("window.frame", () -> { Rect r = new Rect(), g = new Rect(); c.root.getWindowVisibleDisplayFrame(r); anchor.getGlobalVisibleRect(g); return r.toShortString() + " " + g.toShortString() + " " + anchor.isShown() + anchor.isAttachedToWindow() + anchor.hasWindowFocus() + anchor.isLaidOut() + " " + anchor.getWindowVisibility(); });
      say("window.background", () -> c.getWindow().getDecorView().getBackground().getClass().getSimpleName() + " " + Integer.toHexString(c.getWindow().getStatusBarColor()) + " " + Integer.toHexString(c.getWindow().getNavigationBarColor()));
    });
    PopupWindow[] pop = new PopupWindow[1];
    steps.add(() -> { TextView t = new TextView(c); t.setText("popup"); pop[0] = new PopupWindow(t, 150, 90); pop[0].setOutsideTouchable(true); pop[0].setOnDismissListener(() -> log.add("popup")); pop[0].showAsDropDown(anchor, 5, 7); });
    steps.add(() -> { say("popup.below", () -> on(pop[0].getContentView()) + " " + pop[0].isShowing() + pop[0].isAboveAnchor() + pop[0].isFocusable()); pop[0].dismiss(); pop[0].showAtLocation(anchor, Gravity.BOTTOM | Gravity.END, 11, 13); });
    steps.add(() -> { say("popup.corner", () -> on(pop[0].getContentView()) + " " + pop[0].isShowing()); pop[0].update(20, 30, 100, 100); });
    steps.add(() -> { say("popup.moved", () -> on(pop[0].getContentView())); pop[0].dismiss(); say("popup.gone", () -> log + " " + pop[0].isShowing()); });
    ListPopupWindow[] rows = new ListPopupWindow[1];
    steps.add(() -> { ListPopupWindow w = rows[0] = new ListPopupWindow(c); w.setAnchorView(anchor); w.setAdapter(new ArrayAdapter<>(c, android.R.layout.simple_list_item_1, new String[] {"one", "two"})); w.show(); });
    steps.add(() -> { say("popup.list", () -> on(rows[0].getListView()) + " " + rows[0].getListView().getChildCount() + " " + rows[0].getSelectedItemPosition()); rows[0].dismiss(); });
    AlertDialog[] d = new AlertDialog[1];
    steps.add(() -> { d[0] = new AlertDialog.Builder(c).setTitle("Title").setMessage("Message").setPositiveButton("Yes", (x, w) -> log.add("yes" + w)).setNegativeButton(android.R.string.cancel, null).setOnDismissListener(x -> log.add("dismissed")).show(); });
    steps.add(() -> {
      say("dialog.message", () -> on(d[0].getWindow().getDecorView()) + " " + on(d[0].findViewById(android.R.id.message)) + " " + on(d[0].getButton(-1)) + " " + d[0].getButton(-1).getText() + " " + d[0].getButton(-2).getText());
      say("dialog.window", () -> { WindowManager.LayoutParams a = d[0].getWindow().getAttributes(); return a.width + " " + a.height + " " + a.type + " " + Integer.toHexString(a.flags & ~0x01000000) + " " + a.gravity + " " + a.dimAmount + " " + d[0].isShowing() + " " + anchor.hasWindowFocus() + d[0].getWindow().getDecorView().hasWindowFocus(); });
      d[0].getButton(-1).performClick();
    });
    steps.add(() -> { say("dialog.clicked", () -> log + " " + d[0].isShowing()); d[0] = new AlertDialog.Builder(c).setItems(new String[] {"a", "b", "c"}, (x, w) -> log.add("item" + w)).show(); });
    steps.add(() -> { say("dialog.items", () -> on(d[0].getListView()) + " " + d[0].getListView().getChildCount() + " " + on(d[0].getListView().getChildAt(1))); d[0].getListView().performItemClick(d[0].getListView().getChildAt(1), 1, 1); });
    steps.add(() -> { say("dialog.item", () -> log.get(log.size() - 1) + " " + d[0].isShowing()); d[0] = new AlertDialog.Builder(c).setTitle("Pick").setMultiChoiceItems(new String[] {"a", "b"}, new boolean[] {false, true}, null).setPositiveButton("OK", null).show(); });
    steps.add(() -> { say("dialog.choices", () -> on(d[0].getListView()) + " " + d[0].getListView().getCheckedItemPositions() + " " + on(d[0].getWindow().getDecorView())); d[0].dismiss(); });
    Dialog[] plain = new Dialog[1];
    steps.add(() -> { plain[0] = new Dialog(c); plain[0].setContentView(new View(c), new ViewGroup.LayoutParams(300, 200)); plain[0].setTitle("T"); plain[0].show(); });
    steps.add(() -> { say("dialog.plain", () -> on(plain[0].getWindow().getDecorView()) + " " + on(((ViewGroup) plain[0].findViewById(android.R.id.content)).getChildAt(0))); plain[0].getWindow().setLayout(-1, 400); plain[0].getWindow().setGravity(Gravity.BOTTOM); });
    steps.add(() -> { say("dialog.sized", () -> on(plain[0].getWindow().getDecorView())); plain[0].dismiss(); });
    View view = new View(c);
    steps.add(() -> { c.root.addView(view, 50, 50); view.animate().translationX(40).alpha(.5f).setDuration(80).withStartAction(() -> log.add("begin")).withEndAction(() -> log.add("end")); });
    steps.add(() -> say("animate", () -> view.getTranslationX() + " " + view.getAlpha() + " " + log.subList(log.size() - 2, log.size())));
    ViewFlipper flip = new ViewFlipper(c);
    steps.add(() -> {
      c.root.addView(flip, 60, 60);
      flip.addView(new View(c));
      flip.addView(new View(c));
      flip.setInAnimation(c, android.R.anim.fade_in);
      android.view.animation.Animation out = new android.view.animation.AlphaAnimation(1, 0);
      out.setDuration(60);
      flip.setOutAnimation(out);
      flip.showNext();
      log.add("flip" + flip.getChildAt(0).getVisibility() + (flip.getChildAt(0).getAnimation() == out));
    });
    android.webkit.WebView web = new android.webkit.WebView(c);
    steps.add(() -> {
      c.root.addView(web, 600, 600);
      web.setWebViewClient(new android.webkit.WebViewClient() {
        @Override public void onPageFinished(android.webkit.WebView v, String url) { log.add("finished " + url); }
        @Override public void onReceivedError(android.webkit.WebView v, int code, String why, String url) { log.add("error " + url); }
      });
      web.loadDataWithBaseURL("https://example.org/", "<title>A &amp; b</title><h1>Head</h1><p>Text", "text/html", "utf-8", null);
    });
    steps.add(() -> {
      android.os.Bundle b = new android.os.Bundle();
      web.saveState(b);
      android.webkit.WebView again = new android.webkit.WebView(c);
      say("web", () -> web.getTitle() + " " + web.getUrl() + " " + log.get(log.size() - 1) + " " + again.restoreState(b).getSize() + " " + again.canGoBack());
    });
    steps.add(() -> say("animate.flip", () -> log.stream().filter(l -> l.startsWith("flip")).findFirst().get() + " " + flip.getChildAt(0).getAnimation() + " " + flip.getDisplayedChild()));
    List<String> seen = new ArrayList<>();
    steps.add(() -> {
      View v = new View(c) {
        @Override protected void onAttachedToWindow() { super.onAttachedToWindow(); seen.add("attached"); }
        @Override protected void onDetachedFromWindow() { super.onDetachedFromWindow(); seen.add("detached"); }
        @Override protected void onSizeChanged(int w, int h, int ow, int oh) { seen.add("size" + w + h + ow + oh); }
        @Override protected void onMeasure(int w, int h) { super.onMeasure(w, h); if (!seen.contains("measure")) seen.add("measure"); }
        @Override protected void onLayout(boolean ch, int l, int t, int r, int b) { seen.add("layout" + ch); }
        @Override protected void onDraw(android.graphics.Canvas k) { if (!seen.contains("draw")) seen.add("draw"); }
        @Override protected void onVisibilityChanged(View w, int x) { seen.add("visibility" + x); }
        @Override protected void onWindowVisibilityChanged(int x) { super.onWindowVisibilityChanged(x); seen.add("window" + x); }
      };
      c.root.addView(v, 30, 20);
      handler.postDelayed(() -> v.setVisibility(View.INVISIBLE), 80);
      handler.postDelayed(() -> c.root.removeView(v), 160);
    });
    steps.add(() -> say("lifecycle", () -> seen));
    MoreFacts.steps(c, steps);
    steps.add(done);
    next();
  }
}
