package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.function.LongSupplier;
import java.util.regex.Pattern;

/**
 * Web links the app opens outside itself, told to whoever watches this instance (issue 336): `apksim serve` and
 * `apksim beam` attach a `hostwatch` control connection, and get a line `o URL [REDIRECT]` for each link the instance
 * opens nowhere itself (headless: there is no Mac window to open one from; or beamed, whatever its window:
 * BeamSandbox). REDIRECT is the link's `redirect_uri` when one of the app's own filters takes it: a sign-in, whose final
 * address the watcher's user can hand back with `open URL`. The watcher's tab shows the link; nothing is opened here.
 */
public final class HostLinks {
  private HostLinks() {}

  /** What became of a link: a watcher was told, it waits for one, or it is none a tab could be told of. */
  enum Offer { TOLD, WAITING, REFUSED }

  private static final List<PrintWriter> WATCHERS = new CopyOnWriteArrayList<>();
  /**
   * The last links nobody watched for, with when: a watcher attaching within {@link #EARLY_NANOS} hears of them. In Beam
   * whenever it attaches, while this process lives: a detached session's window shows no links once its tab has gone, so
   * the next tab is the only way to them (#1640).
   */
  private static final List<Object[]> EARLY = new java.util.ArrayList<>();
  static final int WAIT_MOST = 4;
  static final long EARLY_NANOS = 30_000_000_000L;
  /** A link's longest form sent on: what a tab's `open URL` may be, too (Session.check). */
  static final int MAX = 4000;
  /** What the other end takes for a link (Session.LINK), which drops any other line without a word. */
  static final Pattern LINE = Pattern.compile("o (https?://\\S{1,4000})(?: ([a-zA-Z][a-zA-Z0-9+.-]*:\\S{0,4000}))?");
  /** The time, which HostLinksCheck moves on by itself. */
  static LongSupplier clock = System::nanoTime;

  /** The control connection's `hostwatch`: lines go out until the watcher hangs up. */
  public static void serve(BufferedReader in, PrintWriter out) {
    out.println("ok hostwatch");
    synchronized (EARLY) {
      // What the app opened before anyone watched (serve attaches as the app starts): told now, if recent.
      long now = clock.getAsLong();
      for (Object[] e : EARLY) if (BeamSandbox.ON || now - (long) e[0] < EARLY_NANOS) out.println((String) e[1]);
      EARLY.clear();
      WATCHERS.add(out);
    }
    try {
      while (in.readLine() != null) {
        // nothing is read: the watcher only listens
      }
    } catch (IOException e) {
      // the watcher went away
    } finally {
      WATCHERS.remove(out);
    }
  }

  /** Tells the watchers of a link, or keeps it for the next one. */
  static Offer offer(String url, String redirect) {
    String line = "o " + url + (redirect == null ? "" : " " + redirect);
    if (!oneToken(url) || (redirect != null && !oneToken(redirect)) || !LINE.matcher(line).matches()) return Offer.REFUSED;
    while (true) {
      synchronized (EARLY) {
        if (WATCHERS.isEmpty()) {
          if (EARLY.size() >= WAIT_MOST) EARLY.remove(0);
          EARLY.add(new Object[] {clock.getAsLong(), line});
          return Offer.WAITING;
        }
      }
      boolean told = false;
      for (PrintWriter w : WATCHERS) {
        synchronized (w) {
          w.println(line);
          if (w.checkError()) WATCHERS.remove(w);
          else told = true;
        }
      }
      if (told) return Offer.TOLD;
      // No watcher took it (each write failed, and they are removed): the link waits like one nobody watched for.
    }
  }

  /**
   * {@link #offer}, with what became of the link in the log: its site only, as its path, query and user part may hold a
   * token. True when the link needs no other way: told, or in Beam, where there is none, waiting. Elsewhere a waiting
   * link is not said to be, as it lasts {@link #EARLY_NANOS} only, and the caller goes on as with no tab.
   */
  public static boolean handOver(String url, String redirect) {
    switch (offer(url, redirect)) {
      case TOLD -> {
        System.err.println("[apksim] link handed to the watching tab: " + site(url)
            + (redirect != null ? " (a sign-in, back to " + redirect.substring(0, redirect.indexOf(':')) + "://)" : ""));
        return true;
      }
      case WAITING -> {
        if (!BeamSandbox.ON) return false;
        System.err.println("[apksim] link waiting for a tab, as none watches this session: " + site(url));
        return true;
      }
      default -> {
        if (BeamSandbox.ON) System.err.println("[apksim] link dropped, not one a tab can show (over " + MAX + " characters, or malformed): " + site(url));
        return false;
      }
    }
  }

  /** A link's scheme, host and port, for the log: never its user part, path or query, nor what could break the line. */
  static String site(String url) {
    // Right after the scheme: a "://" further on is in a path or a query (https:/login?next=https://...).
    int from = url.indexOf(':');
    if (from < 0 || !url.startsWith("://", from)) return "(no address)";
    int to = from + 3;
    while (to < url.length() && "/?#\\".indexOf(url.charAt(to)) < 0) to++;
    String host = url.substring(from + 3, to);
    host = host.substring(host.lastIndexOf('@') + 1).replaceAll("[^A-Za-z0-9.:\\[\\]_-]", "?");
    return url.substring(0, from) + "://" + (host.length() > 100 ? host.substring(0, 100) + "..." : host);
  }

  private static boolean oneToken(String s) {
    if (s.isEmpty() || s.length() > MAX) return false;
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c <= ' ' || c == 0x7f || Character.isWhitespace(c)) return false;
    }
    return true;
  }
}
