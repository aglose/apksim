package dev.apksim;

import android.graphics.Rect;
import android.view.View;
import java.io.Reader;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;

/**
 * Signs an app in on launch from values its owner saved, like a password manager's autofill or a debug build's
 * "fill test credentials" button, so that restarting an instance does not need a person at the keyboard. The owner
 * writes work/autofill/PACKAGE.properties (mode 600; for example from a password manager's CLI):
 *
 * <pre>
 * Server\ URL=https://example:8971
 * Username=...
 * Password=...
 * submit=Connect
 * </pre>
 *
 * Each key names a field by the text a person would read for it: its placeholder or hint, or the label just above
 * it. Fields are found through the accessibility tree (framework API, so minified apps work too), filled with
 * ACTION_SET_TEXT, and then the button whose text is `submit` is pressed. Both field and button matching prefer
 * on-screen nodes (direct text/hint/description, placeholder, or label above a field) and fall back to an off-screen
 * direct match when no on-screen match is present (for example, a form control scrolled below the fold). It signs in
 * at most once per launch, only when every named field (and `submit`, if given) is found, and logs which fields it
 * filled, never their values. The `autofill` command
 * reports where it is ({@link #state}), so a script (scripts/crawl.py --autofill) can wait for the sign-in before it
 * reads the screen; `autofill off` ({@link #disarm}) stops it looking, and `autofill on` ({@link #rearm}) has it look
 * once more, for {@link #REARM_NANOS}, say after a `restart`. Neither happens unless asked. `autofill fill FIELDS`
 * ({@link #given}) hands it a sign-in instead of the file, under --no-autofill too (a serve or beam tab's saved account).
 */
final class Autofill {
  private final Map<String, String> fields = new LinkedHashMap<>();
  private String submit;
  private boolean done;
  private long nextLookNanos;
  private long seenSinceNanos;  // When every field was first matched, unchanged since; 0 when not.
  private String lastTexts;
  private int fills;
  private Map<String, Nodes.Node> filled;  // The nodes filled last, found again by identity: a filled field loses its placeholder.
  private Nodes.Node filledButton;
  private String outcome;  // How it ended (`filled ...`, `gave up: ...`, `idle: ...`, `disarmed`); null while it has not.
  private long armedUntilNanos;  // After `autofill on`: when to stop looking for a form that has not shown; 0 at launch.
  static final long REARM_NANOS = 10_000_000_000L;

  private Autofill() {}

  /**
   * `waiting` (no form with every named field yet), `filling` (filled, checking the values stuck), `done: filled A, B;
   * pressed X`, `gave up: WHY`, `idle: ...` (no form within REARM_NANOS of `autofill on`) or `disarmed` (`autofill
   * off` before anything was typed). Never a value.
   */
  synchronized String state() {
    if (!done) return fills > 0 ? "filling" : "waiting";
    boolean filledIt = outcome != null && outcome.startsWith("filled");
    return filledIt ? "done: " + outcome : outcome;
  }

  /**
   * Stops looking for the form, if nothing has been typed yet; a sign-in under way is left to finish, so the form is
   * never left half done. Answers {@link #state}.
   */
  synchronized String disarm() {
    if (!done && fills == 0) {
      done = true;
      outcome = "disarmed";
    }
    return state();
  }

  /** `autofill on`: look for the form once more, as a launch does (an app that signs in per start shows it again). */
  synchronized void rearm() {
    done = false;
    fills = 0;
    seenSinceNanos = 0;
    lastTexts = null;
    filled = null;
    filledButton = null;
    outcome = null;
    nextLookNanos = 0;
    armedUntilNanos = System.nanoTime() + REARM_NANOS;
  }

  /** The autofill for this package, or null when its owner saved none. */
  static Autofill load(Path cacheRoot, String pkg) {
    Path file = cacheRoot.getParent().resolve("autofill").resolve(pkg + ".properties");
    if (!Files.isReadable(file)) return null;
    Properties p = new Properties();
    try (Reader r = Files.newBufferedReader(file)) {
      p.load(r);
    } catch (Exception e) {
      System.err.println("[apksim] autofill: could not read " + file.getFileName());
      return null;
    }
    Map<String, String> values = new LinkedHashMap<>();
    for (String key : p.stringPropertyNames()) values.put(key, p.getProperty(key));
    Autofill a = of(values);
    if (a != null) System.err.println("[apksim] autofill ready for " + pkg + ": " + a.names());
    return a;
  }

  /**
   * `autofill fill FIELDS`: a sign-in its sender hands over (a dashboard's saved account, say), FIELDS URL-encoded as a
   * form is (`Email+or+username=...&Password=...&submit=Sign+in`, what URLSearchParams writes), so a value keeps its spaces on a command line.
   * Looked for as `autofill on` does, for {@link #REARM_NANOS}. Null when FIELDS names no field, names one by blank
   * text, or is not URL-encoded.
   */
  static Autofill given(String fields) {
    Map<String, String> values = new LinkedHashMap<>();
    for (String pair : fields.split("&")) {
      int eq = pair.indexOf('=');
      if (eq <= 0) return null;
      try {
        values.put(java.net.URLDecoder.decode(pair.substring(0, eq), java.nio.charset.StandardCharsets.UTF_8),
            java.net.URLDecoder.decode(pair.substring(eq + 1), java.nio.charset.StandardCharsets.UTF_8));
      } catch (IllegalArgumentException e) {
        return null;
      }
    }
    Autofill a = of(values);
    if (a != null) a.rearm();
    return a;
  }

  /**
   * Null when no field is named, or one is named by blank text: {@link #says} would take any unlabelled node for it. A
   * blank `submit` (a page that writes every key it keeps) presses nothing, rather than the first unlabelled button.
   */
  private static Autofill of(Map<String, String> values) {
    Autofill a = new Autofill();
    for (Map.Entry<String, String> e : values.entrySet()) {
      if (e.getKey().equals("submit")) a.submit = e.getValue().isBlank() ? null : e.getValue();
      else if (e.getKey().isBlank()) return null;
      else a.fields.put(e.getKey(), e.getValue());
    }
    return a.fields.isEmpty() ? null : a;
  }

  /** The fields it fills and the button it presses, by name: never a value. */
  String names() {
    return String.join(", ", fields.keySet()) + (submit != null ? ", then " + submit : "");
  }

  /**
   * Called from the main loop; looks at the screen twice a second until it has signed in once. Apps often fill
   * their own form a moment after it appears (a remembered server, say), so it waits until the fields have sat
   * unchanged for 1.5 s, fills them, checks on the next look that the values stuck (filling again up to three
   * times), and only then presses the button.
   */
  synchronized void tick(java.util.function.Supplier<List<View>> rootViews) {
    long now = System.nanoTime();
    if (done || now < nextLookNanos) return;
    if (fills == 0 && seenSinceNanos == 0 && armedUntilNanos != 0 && now > armedUntilNanos) {
      done = true;
      outcome = "idle: no form within " + REARM_NANOS / 1_000_000_000L + " s";
      return;
    }
    List<View> roots = rootViews.get();
    nextLookNanos = now + 500_000_000L;
    if (fills > 0) {
      verify();
      return;
    }
    List<Nodes.Node> all = new ArrayList<>();
    // A page can copy the app's labels. It must supply neither fields nor labels nor the submit button.
    Nodes.walk(roots, v -> !(v instanceof android.webkit.WebView), all::add);
    Map<String, Nodes.Node> found = new LinkedHashMap<>();
    StringBuilder texts = new StringBuilder();
    for (String key : fields.keySet()) {
      Nodes.Node field = fieldFor(key, all);
      if (field == null || found.containsValue(field)) {
        seenSinceNanos = 0;  // Not this screen, or not yet.
        return;
      }
      found.put(key, field);
      texts.append(field.text()).append('\0');
    }
    Nodes.Node button = submit == null ? null : buttonFor(submit, all);
    if (submit != null && button == null) return;
    if (seenSinceNanos == 0 || !texts.toString().equals(lastTexts)) {
      seenSinceNanos = now;
      lastTexts = texts.toString();
      return;
    }
    if (now - seenSinceNanos < 1_500_000_000L) return;
    filled = found;
    filledButton = button;
    fill();
  }

  private void fill() {
    fills++;
    for (Map.Entry<String, Nodes.Node> e : filled.entrySet()) {
      // The flight recorder leaves a password out of the requests that carry it, as it does a typed one.
      if (e.getValue().info.isPassword()) FlightRecorder.leftOutValue(fields.get(e.getKey()));
      e.getValue().setText(fields.get(e.getKey()));
    }
  }

  /** Filled last time: did it stick? Password fields may not report their text, so only the others are checked. */
  private void verify() {
    boolean stuck = true;
    for (Map.Entry<String, Nodes.Node> e : filled.entrySet()) {
      Nodes.Node now = e.getValue().refresh();
      if (now == null) {
        done = true;
        outcome = "gave up: the form went away before it could be checked";
        System.err.println("[apksim] autofill: the form went away before it could be checked");
        return;
      }
      if (!now.info.isPassword() && !reads(now, fields.get(e.getKey()))) stuck = false;
    }
    if (stuck) {
      done = true;
      boolean pressed = filledButton != null && filledButton.click();
      outcome = "filled " + String.join(", ", filled.keySet())
          + (filledButton == null ? "" : pressed ? "; pressed " + submit : "; could not press " + submit);
      System.err.println("[apksim] autofill: " + outcome);
    } else if (fills == 3) {
      done = true;
      outcome = "gave up: the app kept replacing the values";
      System.err.println("[apksim] autofill: the app kept replacing the values; gave up without pressing " + submit);
    } else {
      fill();
    }
  }

  /**
   * Does the field read `want`? An empty View field reads back its hint (TextView's accessibility text), so an empty
   * value (a page's blank optional field) sticks when the field shows its hint.
   */
  private static boolean reads(Nodes.Node n, String want) {
    String got = n.text();
    if (got.equals(want)) return true;
    return want.isEmpty() && (n.info.isShowingHintText() || got.equals(n.hint()));
  }

  private static String norm(String s) {
    return s.trim().toLowerCase(Locale.ROOT);
  }

  private static boolean says(Nodes.Node n, String key) {
    String k = norm(key);
    return norm(n.text()).equals(k) || norm(n.hint()).equals(k) || norm(n.description()).equals(k);
  }

  /**
   * An editable node that says [key] itself, holds a placeholder saying it, or sits just below a label saying it.
   * Prefers on-screen matches and falls back to an off-screen direct match when no on-screen match is present.
   */
  private static Nodes.Node fieldFor(String key, List<Nodes.Node> all) {
    Rect fb = new Rect();
    Rect tb = new Rect();
    Nodes.Node offscreen = null;
    for (Nodes.Node f : all) {
      if (!f.info.isEditable()) continue;
      Nodes.boundsInScreen(f.info, fb);
      if (!f.onScreen(fb)) {
        if (offscreen == null && says(f, key)) offscreen = f;
        continue;
      }
      if (says(f, key)) return f;
      for (Nodes.Node t : all) {
        if (t == f || t.info.isEditable() || !says(t, key)) continue;
        Nodes.boundsInScreen(t.info, tb);
        if (t.onScreen(tb) && fb.contains(tb)) return f;  // Placeholder inside the field.
      }
    }
    Nodes.Node best = null;
    int bestGap = Integer.MAX_VALUE;
    for (Nodes.Node label : all) {
      if (label.info.isEditable() || !says(label, key)) continue;
      Nodes.boundsInScreen(label.info, tb);
      if (!label.onScreen(tb)) continue;
      for (Nodes.Node f : all) {
        if (!f.info.isEditable()) continue;
        Nodes.boundsInScreen(f.info, fb);
        if (!f.onScreen(fb)) continue;
        int gap = fb.top - tb.bottom;
        boolean below = gap >= -4 && gap < 120 && fb.left < tb.right && fb.right > tb.left;
        if (below && gap < bestGap) {
          best = f;
          bestGap = gap;
        }
      }
    }
    return best != null ? best : offscreen;
  }

  /**
   * A clickable node that says [text], or contains a node that does. Prefers on-screen matches and falls back to an
   * off-screen direct match when no on-screen match is present.
   */
  private static Nodes.Node buttonFor(String text, List<Nodes.Node> all) {
    Rect cb = new Rect();
    Rect tb = new Rect();
    Nodes.Node offscreen = null;
    for (Nodes.Node c : all) {
      if (!c.info.isClickable() || c.info.isEditable()) continue;
      Nodes.boundsInScreen(c.info, cb);
      if (!c.onScreen(cb)) {
        if (offscreen == null && says(c, text)) offscreen = c;
        continue;
      }
      if (says(c, text)) return c;
      for (Nodes.Node t : all) {
        if (t == c || !says(t, text)) continue;
        Nodes.boundsInScreen(t.info, tb);
        if (t.onScreen(tb) && cb.contains(tb)) return c;
      }
    }
    return offscreen;
  }
}
