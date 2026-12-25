package dev.apksim;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * What apksim is known to lack, said when an app meets it (website/pages/limitations.md lists it all): the manifest
 * declarations it ignores, in one line at launch ({@link Declared}), the first real use of a subsystem it has only
 * a silent stand-in for ({@link #used}), and a partially supported subsystem's own limitation ({@link #note}), each
 * one line a run. All are in {@code gaps}, on the exit line (Exits.log) and in a native crash's summary.
 * {@link Gaps} is the other half: framework natives nobody knew were missing.
 *
 * <p>Kept in system properties, not statics: AppInfo reads the manifest outside Robolectric's sandbox, the shadows and
 * Host run inside it, and each side has its own copy of this class. The manifest's facts come out of the parse every
 * launch makes anyway (AppInfo.load), so there is nothing to keep in the APK's cache and nothing there to go stale.
 *
 * <p>scripts/compat.py words the same findings before a launch ({@code declared}); scripts/known-gaps-check.py holds
 * the two to the same text, and each key of {@link #USES} to a `missing` row of scripts/subsystem-audit.py's STATUS.
 */
public final class KnownGaps {
  private KnownGaps() {}

  static final String PAGE = "https://apksim.dev/latest/limitations/";
  private static final String DECLARED = "apksim.knownGaps.declared";
  private static final String USED = "apksim.knownGaps.used";
  private static final String NOTES = "apksim.knownGaps.notes";

  /**
   * Subsystems an app can use without any sign that nothing happens (no exception, no error callback, no "not
   * available" answer to ask for first), by subsystem-audit.py's key: checked one by one with testapks/gaps-fixture.
   */
  private static final Map<String, String> USES = Map.of(
      "webview", "WebView pages do not load: the view stays blank and WebViewClient hears nothing",
      "webview-network", "WebView does not call shouldInterceptRequest for localhost with a port or without a network, this Mac's own addresses and sites WebKit only opens with their own certificate yet: those are asked themselves",
      "webview-input", "WebView pages have no date, time, colour or file picker, no pinch zoom and no text selection by touch yet",
      "webview-dialogs", "WebView pages have no alert, confirm or prompt yet: each is answered as dismissed",
      "telephony-sms", "SMS are not sent: there is no radio, and no sent or delivered intent follows",
      "microphone", "MediaRecorder records silence: a simulated microphone (--mic) reaches AudioRecord only");

  /** The manifest's declarations apksim ignores, collected from AppInfo's parse: its tags in order. */
  static final class Declared {
    private String pkg = "";
    private String own = "";
    private boolean sharedUid;
    private int components;
    private int providers;
    private int isolated;
    private final Set<String> processes = new LinkedHashSet<>();
    private final Set<String> providerProcesses = new LinkedHashSet<>();

    void tag(String tag, Map<String, String> a) {
      switch (tag) {
        case "manifest" -> {
          if (!pkg.isEmpty()) return;
          own = pkg = a.getOrDefault("package", "");
          // With sharedUserMaxSdkVersion below 37 a new install on Android 17 has a user id of its own too.
          sharedUid = !a.getOrDefault("android:sharedUserId", "").isEmpty()
              && number(a.get("android:sharedUserMaxSdkVersion"), 37) >= 37;
        }
        case "application" -> {
          String p = a.getOrDefault("android:process", "");
          if (!p.isEmpty()) own = full(p);
        }
        case "activity", "service", "receiver", "provider" -> {
          if ("false".equals(a.get("android:enabled"))) return;  // not started on a device either
          if (tag.equals("service") && "true".equals(a.get("android:isolatedProcess"))) {
            isolated++;
            return;
          }
          String p = a.getOrDefault("android:process", "");
          if (p.isEmpty() || full(p).equals(own)) return;
          boolean provider = tag.equals("provider");
          if (provider) providers++;
          else components++;
          (provider ? providerProcesses : processes).add(p);
        }
        default -> {}
      }
    }

    private String full(String process) {
      return process.startsWith(":") ? pkg + process : process;
    }

    /** The findings in words, or "" when the manifest declares none. */
    String text() {
      List<String> l = new ArrayList<>();
      if (components > 0 && !AppProcesses.on) {
        l.add(count(components, "component") + " with android:process (" + names(processes) + ") "
            + (components == 1 ? "runs" : "run") + " in the app's one process");
      }
      if (providers > 0 && !AppProcesses.on) {
        l.add(count(providers, "content provider") + " with android:process (" + names(providerProcesses) + ") "
            + (providers == 1 ? "is" : "are") + " not created");
      }
      if (isolated > 0) {
        l.add(count(isolated, "isolatedProcess service") + " " + (isolated == 1 ? "runs" : "run")
            + " in the app's one process, not isolated");
      }
      if (sharedUid) l.add("sharedUserId is ignored");
      return String.join(", ", l);  // not "; ", which joins a command's lines
    }

    private static String count(int n, String what) {
      return n + " " + what + (n == 1 ? "" : "s");
    }

    /** Three names at most, each as the manifest has it but printable and short: they come from the APK. */
    private static String names(Set<String> names) {
      StringBuilder b = new StringBuilder();
      int n = 0;
      for (String s : names) {
        if (n == 3) return b.append(" and ").append(names.size() - 3).append(" more").toString();
        String t = s.replaceAll("[^\\x21-\\x7e]", "?");
        b.append(n++ > 0 ? ", " : "").append(t.length() > 60 ? t.substring(0, 60) + "..." : t);
      }
      return b.toString();
    }

    private static int number(String v, int otherwise) {
      try {
        return v == null || v.isEmpty() ? otherwise : Integer.decode(v.trim());
      } catch (NumberFormatException e) {
        return otherwise;
      }
    }
  }

  /** At each launch (AppInfo.load): the manifest's line, and no use yet (a standby's warm-up is not the app's). */
  static void launched(Declared d) {
    String text = d.text();
    System.setProperty(DECLARED, text);
    System.clearProperty(USED);
    System.clearProperty(NOTES);
    if (text.isEmpty()) return;
    if (!Boolean.getBoolean("apksim.quiet")) {
      System.err.println("[apksim] known gaps: the manifest declares what apksim ignores: " + text + ". " + PAGE + "#one-process-per-app");
    }
    forCrashSummary();
  }

  /** Where the limitations page says more. */
  private static String page(String key) {
    return key.startsWith("webview") ? PAGE + "#webview-pages" : PAGE;
  }

  /** The app used a subsystem of {@link #USES} through {@code call}: one line on stderr, for the first use of a run. */
  public static synchronized void used(String key, String call) {
    String before = System.getProperty(USED, "");
    if ((";" + before).contains(";" + key + "=")) return;
    System.setProperty(USED, before + key + "=" + call + ";");
    if (!Boolean.getBoolean("apksim.quiet")) {
      System.err.println("[apksim] known gaps: the app called " + call + ". " + USES.get(key) + ". " + page(key));
    }
    forCrashSummary();
  }

  /**
   * A limitation of a subsystem apksim partly supports, said once when the app reaches it: text has no semicolon.
   */
  static synchronized void note(String key, String text) {
    String before = System.getProperty(NOTES, "");
    if ((";" + before).contains(";" + key + "=")) return;
    System.setProperty(NOTES, before + key + "=" + text + ";");
    if (!Boolean.getBoolean("apksim.quiet")) {
      System.err.println("[apksim] known gaps: " + text + ". " + PAGE);
    }
    forCrashSummary();
  }

  /** What was declared and used this run, an entry each; empty for an app that met none. */
  static List<String> entries() {
    List<String> l = new ArrayList<>();
    String declared = System.getProperty(DECLARED, "");
    if (!declared.isEmpty()) l.add("manifest: " + declared);
    for (Map.Entry<String, String> u : uses().entrySet()) l.add(u.getValue() + ": " + USES.get(u.getKey()));
    for (String n : notes().values()) l.add(n);
    return l;
  }

  private static Map<String, String> uses() {
    Map<String, String> m = new LinkedHashMap<>();
    for (String u : System.getProperty(USED, "").split(";")) {
      int eq = u.indexOf('=');
      if (eq > 0 && USES.containsKey(u.substring(0, eq))) m.put(u.substring(0, eq), u.substring(eq + 1));
    }
    return m;
  }

  private static Map<String, String> notes() {
    Map<String, String> m = new LinkedHashMap<>();
    for (String n : System.getProperty(NOTES, "").split(";")) {
      int eq = n.indexOf('=');
      if (eq > 0) m.put(n.substring(0, eq), n.substring(eq + 1));
    }
    return m;
  }

  /** The exit line, or null. */
  static String exitLine() {
    List<String> l = entries();
    return l.isEmpty() ? null : "[apksim] known gaps in this run: " + String.join(" | ", l);
  }

  /**
   * The exit line in this process's scratch folder, where the launcher's --crash-summary and the SIGSYS handler
   * (native/crashnotes.c) find it: no Java runs once native code has crashed. serve and beam have no such folder.
   */
  private static void forCrashSummary() {
    String dir = System.getenv("APKSIM_SCRATCH");
    if (dir == null || dir.isEmpty()) return;
    try {
      java.nio.file.Files.writeString(java.nio.file.Path.of(dir, "known-gaps"), exitLine() + "\n");
    } catch (java.io.IOException | RuntimeException e) {
      // The summary goes without it.
    }
  }
}
