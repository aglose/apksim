package dev.apksim.serve;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.TimeUnit;

/**
 * A trusted site asks the Mac's owner to switch apksim to another release (issue 768, docs/beam.md "Switching the
 * version from a page"): `apksim use X.Y.Z` without the terminal. The page names a version, nothing else; the owner
 * confirms every switch in a dialog, whatever the site was allowed before. The release is then fetched and verified
 * while this agent keeps answering, and pinned only once no session runs (a page may ask for it during one: `after`); the agent then ends, and launchd starts the
 * pinned release at the page's next request. scripts/use.sh does the fetching, verifying and pinning.
 */
final class VersionSwitch {
  /** Why a switch did not happen, as use.sh's exit codes tell it. */
  private static final int UNSUPPORTED = 3, DOWNLOAD = 4, VERIFY = 5;
  private static final long FETCH_MINUTES = 30;
  /**
   * `apksim beam config switch-version`, when a page does not say: `before` the next session (a running one refuses the
   * request), `after` the sessions running now (confirmed and fetched meanwhile), or `off` (no page may ask).
   */
  static final List<String> WHEN = List.of("before", "after", "off");

  /** The agent's side: what it runs, and how it ends. */
  interface Host {
    /** True when a session runs or is about to: a start being answered, or a grant not used yet. */
    boolean inUse();

    /** Refuses new sessions from here on if none runs or is about to (true), else changes nothing (false). */
    boolean close();

    /** The owner's setting, one of {@link #WHEN}, as it is now. */
    String when();

    /** Takes new sessions again (the pin could not be written). */
    void reopen();

    /** Ends the agent; launchd starts the release pinned now at the next request. */
    void exit();
  }

  /** What `GET /beam/version` answers: where a switch is, or how the last one ended. */
  private record Status(String state, String to, String error) {}

  private final Beam agent;
  private final Host host;
  private final String current;
  /** The Homebrew or install.sh folder this agent was started from (it may itself be a release pinned there), or null. */
  private final Path install;
  private boolean running;  // guarded by this: one switch at a time, from the request to its end
  private volatile Status status = new Status("idle", null, null);

  /** `restarts`: launchd starts the agent again. One started by hand would leave the page without any. */
  VersionSwitch(Beam agent, Host host, String current, boolean restarts) {
    this.agent = agent;
    this.host = host;
    this.current = current;
    String dir = System.getenv("APKSIM_INSTALL");  // set by the launcher, for such an install only
    this.install = restarts && dir != null && !dir.isEmpty() && version(current) != null ? Path.of(dir) : null;
  }

  /** Whether a page may ask (`/beam/hello`'s `switchVersion`); false too once the install was replaced by an upgrade. */
  boolean offered() {
    return install != null && !"off".equals(host.when()) && Files.isExecutable(install.resolve("scripts/use.sh")) && Files.isExecutable(install.resolve("apksim"));
  }

  /** `X.Y.Z` as three numbers, or null: exactly that, no `v`, no leading zeros, nothing around it. */
  static int[] version(String s) {
    if (s == null || !s.matches("(0|[1-9][0-9]{0,5})(\\.(0|[1-9][0-9]{0,5})){2}")) return null;
    String[] p = s.split("\\.");
    return new int[] {Integer.parseInt(p[0]), Integer.parseInt(p[1]), Integer.parseInt(p[2])};
  }

  /** An answer: the HTTP status and its JSON (`result` is for the page's code, `error` for its user). */
  record Answer(int http, String json) {}

  private Answer answer(int http, String result, String to, String error) {
    return new Answer(http, "{\"result\":" + Http.q(result) + ",\"from\":" + Http.q(current) + (to == null ? "" : ",\"to\":" + Http.q(to))
        + (error == null ? "" : ",\"error\":" + Http.q(error)) + "}");
  }

  /** `POST /beam/version`, from a site already known to be trusted. Waits for the owner's answer, not for the download. `when`: `before`, `after` or null (the owner's setting). */
  Answer request(String origin, String to, String when) {
    int[] want = version(to);
    if (want == null) return answer(400, "invalid", null, "\"version\" takes an exact release such as \"0.87.0\", and \"when\" takes \"before\" or \"after\"");
    if (!offered()) return answer(409, "unavailable", to, "this Mac's apksim cannot switch from a page: run apksim use " + to + " in a terminal");
    boolean after = "after".equals(when != null ? when : host.when());
    if (to.equals(current)) return answer(200, "same", to, null);
    synchronized (this) {
      if (running) return answer(409, "busy", to, "another version switch is under way on this Mac");
      running = true;
    }
    Status last = status;  // the last switch's, when this one gets no further than the request
    boolean going = false;
    try {
      Ran check = use("--check", to);
      if (check.code != 0) return answer(409, check.code == UNSUPPORTED ? "unsupported" : "failed", to, check.said);
      boolean inUse = host.inUse();
      if (inUse && !after) return answer(409, "busy", to, "apksim is running a session on this Mac: try again when it has ended");
      status = new Status("asking", to, null);
      Beam.Reply reply = agent.allowedToSwitch(origin, current, to, java.util.Arrays.compare(want, version(current)) < 0, inUse);
      if (reply != Beam.Reply.YES) {
        last = new Status("idle", null, null);
        return reply == Beam.Reply.NO ? answer(403, "declined", to, "this Mac's owner did not allow the switch")
            : answer(403, "no-answer", to, "nobody answered apksim's dialog on this Mac");
      }
      status = new Status("fetching", to, null);
      going = true;
      Thread.ofPlatform().daemon().name("apksim-beam-switch").start(() -> run(to, after));
      return answer(202, "accepted", to, null);
    } finally {
      if (!going) done(last);
    }
  }

  /** The end of a switch that did not happen: another may be asked for as soon as a page can read how this one ended. */
  private synchronized void done(Status how) {
    running = false;
    status = how;
  }

  /** True from the owner's yes to the end: the agent does not idle out meanwhile. */
  boolean working() {
    return List.of("fetching", "waiting", "restarting").contains(status.state);
  }

  /** `GET /beam/version`. */
  String statusJson() {
    Status s = status;
    return "{\"version\":" + Http.q(current) + ",\"switchVersion\":" + offered() + ",\"state\":" + Http.q(s.state)
        + (s.to == null ? "" : ",\"to\":" + Http.q(s.to)) + (s.error == null ? "" : ",\"error\":" + Http.q(s.error)) + "}";
  }

  private void run(String to, boolean after) {
    Status failed;
    try {
      failed = fetchAndPin(to, after);
    } catch (RuntimeException e) {
      System.err.println("[beam] version switch: " + e);
      failed = new Status("failed", to, "the switch failed (the agent's log says why)");
    }
    if (failed == null) {
      System.err.printf("[beam] switched from %s to %s: exiting (launchd starts it for the next page)%n", current, to);
      host.exit();
      return;
    }
    System.err.printf("[beam] still on %s, no switch to %s: %s%n", current, to, failed.error);
    host.reopen();
    done(failed);
  }

  /** Null once `to` is pinned, else why it is not. */
  private Status fetchAndPin(String to, boolean after) {
    Ran got = use("--fetch", to);
    if (got.code != 0) {
      return new Status(switch (got.code) {
        case UNSUPPORTED -> "unsupported";
        case DOWNLOAD -> "download-failed";
        case VERIFY -> "verify-failed";
        default -> "failed";
      }, to, got.said);
    }
    // No session is ended for this. `after`: the switch waits for the last one's end, unless the owner turns it off
    // meanwhile. Otherwise one that started during the download makes it give way; the release is kept, so a retry is quick.
    while (!host.close()) {
      if (!after) return new Status("busy", to, "a session started on this Mac meanwhile: try again when it has ended");
      if ("off".equals(host.when())) return new Status("cancelled", to, "this Mac's owner turned version switches off");
      if (!"waiting".equals(status.state)) status = new Status("waiting", to, null);
      try {
        Thread.sleep(250);
      } catch (InterruptedException e) {
        return new Status("failed", to, "interrupted");
      }
    }
    status = new Status("restarting", to, null);
    Ran pin = use("--pin", to);
    return pin.code == 0 ? null : new Status("failed", to, pin.said);
  }

  private record Ran(int code, String said) {}

  /** One step of the install's scripts/use.sh, and its last line for the page. */
  private Ran use(String step, String to) {
    ProcessBuilder pb = new ProcessBuilder(List.of(install.resolve("scripts/use.sh").toString(), install.toString(),
        install.resolve("apksim").toString(), step, to)).redirectErrorStream(true).redirectInput(ProcessBuilder.Redirect.from(new java.io.File("/dev/null")));
    try {
      Process p = pb.start();
      var output = new java.util.concurrent.CompletableFuture<String>();
      Thread.ofVirtual().name("apksim-beam-use").start(() -> {
        try {
          output.complete(new String(p.getInputStream().readAllBytes(), StandardCharsets.UTF_8));
        } catch (IOException e) {
          output.complete("");
        }
      });
      if (!p.waitFor(FETCH_MINUTES, TimeUnit.MINUTES)) {
        p.descendants().forEach(ProcessHandle::destroy);
        p.destroy();
        p.waitFor(5, TimeUnit.SECONDS);  // it removes what it had downloaded
        return new Ran(DOWNLOAD, "fetching " + to + " took over " + FETCH_MINUTES + " minutes");
      }
      String out;
      try {
        out = output.get(5, TimeUnit.SECONDS);  // ended: closed, unless a child it left holds the pipe
      } catch (java.util.concurrent.ExecutionException | java.util.concurrent.TimeoutException e) {
        out = "";
      }
      if (p.exitValue() != 0) System.err.println("[beam] apksim use " + step + " " + to + ": " + out.strip());
      // Only the script's own words go to the page, never another tool's output (which may name this Mac's folders).
      String said = out.lines().filter(l -> l.startsWith("apksim use: ")).reduce((a, b) -> b).map(l -> l.substring(12)).orElse("the switch failed (the agent's log says why)");
      return new Ran(p.exitValue(), said);
    } catch (IOException e) {
      System.err.println("[beam] apksim use " + step + ": " + e);
      return new Ran(1, "the switch failed (the agent's log says why)");
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
      return new Ran(1, "interrupted");
    }
  }
}
