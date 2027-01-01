package dev.apksim;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.io.PrintWriter;
import java.io.StringReader;
import java.io.StringWriter;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.util.List;

/**
 * Checks what becomes of the links an app opens outside itself ({@link HostLinks}) and of the Mac's share menu and sign-in
 * session ({@link SimWindow}) on a plain JVM, with no window library loaded (scripts/check-host-links.sh, which runs it as
 * an ordinary instance and with -Dapksim.beamSandbox=true): issue 1640. Time is a counter here, so nothing waits.
 */
public final class HostLinksCheck {
  private HostLinksCheck() {}

  private static final boolean BEAM = BeamSandbox.ON;
  private static final String SIGN_IN = "https://user:pass-secret@signin.example.invalid:8443/authorize?state=query-secret";
  private static final String BACK = "example://callback?nonce=redirect-secret";
  private static int failed;
  private static long now;
  private static String log;

  public static void main(String[] args) throws Exception {
    HostLinks.clock = () -> now;
    waiting();
    refused();
    told();
    watcherGone();
    guards();
    if (failed > 0) {
      System.err.println("host links (" + (BEAM ? "beam" : "ordinary") + "): " + failed + " check(s) failed");
      System.exit(1);
    }
    System.out.println("host links (" + (BEAM ? "beam" : "ordinary") + "): passed");
  }

  private static void waiting() {
    // Handled in Beam, where the next tab is the link's only way; elsewhere the caller goes on as before, with no line.
    expect("a link nobody watches for is handled only in Beam", handOver(SIGN_IN, BACK), BEAM);
    expect("the log says it waits, in Beam only", log.startsWith("[apksim] link waiting for a tab"), BEAM);
    expect("the log names its site", log.contains("https://signin.example.invalid:8443"), BEAM);
    expect("elsewhere the log says nothing", log.isEmpty(), !BEAM);
    now += HostLinks.EARLY_NANOS - 1;
    expect("a link just under 30 s old reaches a new watcher", watch(), List.of("o " + SIGN_IN + " " + BACK));
    expect("a link is delivered once", watch(), List.of());
    handOver(SIGN_IN, BACK);
    now += HostLinks.EARLY_NANOS + 1;
    expect("one over 30 s old does in Beam only", watch(), BEAM ? List.of("o " + SIGN_IN + " " + BACK) : List.of());
    expect("an expired link is gone, not kept", watch(), List.of());
    for (int i = 0; i <= HostLinks.WAIT_MOST; i++) handOver("https://n" + i + ".example.invalid/", null);
    expect("the last four wait, in order", watch(), List.of("o https://n1.example.invalid/", "o https://n2.example.invalid/",
        "o https://n3.example.invalid/", "o https://n4.example.invalid/"));
  }

  private static void refused() throws Exception {
    String tooLong = "https://long.example.invalid/?t=long-secret" + "x".repeat(HostLinks.MAX);
    for (String url : new String[] {tooLong, "https://space.example.invalid/a b", "https://line.example.invalid/\no https://other.example.invalid/",
        "https:opaque", "https:/login?token=path-secret&next=https://x.example.invalid", "https:x\n[apksim] fake-secret://h", "https://", ""}) {
      String what = url.length() > 60 ? "a link too long" : "\"" + url.replace('\n', '|') + "\"";
      expect(what + " is not handled", handOver(url, null), false);
      expect(what + " is not said to wait", log.contains("waiting") || log.contains("handed"), false);
      expect(what + " is said to be dropped, in Beam only", log.startsWith("[apksim] link dropped"), BEAM);
      expect(what + " takes one line at most", log.lines().count() <= 1, true);
    }
    expect("a redirect that is no address refuses the link", HostLinks.offer("https://a.example.invalid/", "not_one"), HostLinks.Offer.REFUSED);
    expect("no refused link waits", watch(), List.of());
    // What the agent takes for a link: any other line it drops, which this end would have said was handed over.
    java.lang.reflect.Field taken = Class.forName("dev.apksim.serve.Session").getDeclaredField("LINK");
    taken.setAccessible(true);
    expect("this end and the agent agree on what a link is", HostLinks.LINE.pattern(), ((java.util.regex.Pattern) taken.get(null)).pattern());
  }

  private static void told() throws Exception {
    StringWriter to = new StringWriter();
    java.io.PipedWriter end = new java.io.PipedWriter();
    BufferedReader in = new BufferedReader(new java.io.PipedReader(end));
    Thread watcher = new Thread(() -> HostLinks.serve(in, new PrintWriter(to, true)), "apksim-host-links-check");
    watcher.start();
    for (int i = 0; i < 500 && watcher.getState() != Thread.State.WAITING && watcher.getState() != Thread.State.TIMED_WAITING; i++) Thread.sleep(10);
    expect("a watched link is handled", handOver(SIGN_IN, BACK), true);
    expect("the watcher is told", to.toString().lines().toList(), List.of("ok hostwatch", "o " + SIGN_IN + " " + BACK));
    expect("the log says so", log.strip(), "[apksim] link handed to the watching tab: https://signin.example.invalid:8443 (a sign-in, back to example://)");
    end.close();
    watcher.join(5000);
    expect("a told link does not wait too", watch(), List.of());
  }

  /** A watcher whose connection fails the write, which its thread has not noticed: the link is not lost with it. */
  private static void watcherGone() throws Exception {
    java.io.PipedWriter end = new java.io.PipedWriter();
    BufferedReader in = new BufferedReader(new java.io.PipedReader(end));
    Writer broken = new Writer() {
      private boolean greeted;

      @Override
      public void write(char[] c, int from, int length) throws java.io.IOException {
        if (greeted) throw new java.io.IOException("gone");
      }

      @Override
      public void flush() {
        greeted = true;
      }

      @Override
      public void close() {}
    };
    Thread watcher = new Thread(() -> HostLinks.serve(in, new PrintWriter(broken, true)), "apksim-host-links-check");
    watcher.start();
    for (int i = 0; i < 500 && watcher.getState() != Thread.State.WAITING && watcher.getState() != Thread.State.TIMED_WAITING; i++) Thread.sleep(10);
    expect("a link whose write fails waits", HostLinks.offer("https://gone.example.invalid/", null), HostLinks.Offer.WAITING);
    expect("and reaches the next", watch(), List.of("o https://gone.example.invalid/"));
    end.close();
    watcher.join(5000);
  }

  /** With a window (as far as SimWindow knows): the native methods, which are not loaded here, are asked outside Beam only. */
  private static void guards() throws Exception {
    java.lang.reflect.Field headless = SimWindow.class.getDeclaredField("headless");
    headless.setAccessible(true);
    headless.setBoolean(null, false);
    expect("the share menu is asked for outside Beam only", asksMac(() -> SimWindow.share("text", null)), !BEAM);
    expect("the sign-in session is asked for outside Beam only",
        asksMac(() -> SimWindow.webAuth("https://signin.example.invalid/", "example", null, null)), !BEAM);
    headless.setBoolean(null, true);
  }

  private static boolean asksMac(Runnable what) {
    try {
      what.run();
      return false;
    } catch (UnsatisfiedLinkError e) {
      return true;
    }
  }

  /** What a watcher attaching now is told, after the greeting. */
  private static List<String> watch() {
    StringWriter out = new StringWriter();
    HostLinks.serve(new BufferedReader(new StringReader("")), new PrintWriter(out, true));
    List<String> lines = out.toString().lines().toList();
    expect("a watcher is greeted", lines.get(0), "ok hostwatch");
    return lines.subList(1, lines.size());
  }

  /** {@link HostLinks#handOver}, with what it logged in {@link #log}, which never holds a secret. */
  private static boolean handOver(String url, String redirect) {
    PrintStream err = System.err;
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    System.setErr(new PrintStream(bytes, true, StandardCharsets.UTF_8));
    boolean handled;
    try {
      handled = HostLinks.handOver(url, redirect);
    } finally {
      System.setErr(err);
    }
    log = bytes.toString(StandardCharsets.UTF_8);
    expect("the log holds no secret", log.contains("secret"), false);
    return handled;
  }

  private static void expect(String name, Object got, Object want) {
    if (want.equals(got)) return;
    System.err.println("FAIL " + name + ": want " + want + ", got " + got);
    failed++;
  }
}
