package dev.apksim.art;

/** One control client's wait. Poll on the normal main loop so input, quit and other clients still run. */
final class Settle {
  private final Control.Request request;
  private final boolean checked;
  private final long start = System.nanoTime();
  private final int max, quiet, horizon, treeQuiet;
  private long since = -1, treeSince, sample;
  private int frames;
  private String tree;

  Settle(Control.Request request, boolean checked, String line, int frames) {
    this.request = request;
    this.checked = checked;
    this.frames = frames;
    String[] a = line.split("\\s+");
    if (a.length > 6 || a.length > 4 && !a[4].equals("tree")) throw new IllegalArgumentException();
    max = time(a, 1, 10000);
    quiet = time(a, 2, 200);
    horizon = time(a, 3, 1000);
    treeQuiet = a.length > 4 ? time(a, 5, 150) : 0;
  }

  private static int time(String[] a, int i, int fallback) {
    int n = a.length > i ? Integer.parseInt(a[i]) : fallback;
    if (n < 0) throw new IllegalArgumentException();
    return n;
  }

  Control.Request request() { return request; }

  void fail(String reason) {
    request.answer().complete((checked ? "failed " : "") + reason);
  }

  boolean done(Framework app) {
    long elapsed = (System.nanoTime() - start) / 1_000_000L;
    boolean drew = frames != app.frames();
    frames = app.frames();
    boolean loading = app.vm.nativeWebView && dev.apksim.webview.Mac.loading();
    boolean busy = loading || app.commands.scriptBusy()
        || (!app.stack.isEmpty() && (app.dirty || app.held)) || app.nextSettleDelay() <= horizon;
    if (app.vm.processes != null && !app.vm.processes.isOther()) {
      for (Screen screen : app.stack) {
        if (screen.remote != null && !screen.remoteEnded && app.vm.processes.busy(screen, horizon)) busy = true;
        if (!screen.translucent()) break;
      }
    }
    if (busy) since = -1;
    else if (since < 0 || drew) since = elapsed;
    String result;
    if (since >= 0 && elapsed - since >= quiet) result = "settled in " + elapsed + " ms";
    else {
      // Only let a stable tree stand in for *continuing* frames, never an upcoming delayed action.
      if (!loading && !app.commands.scriptBusy() && treeQuiet > 0 && drew && elapsed >= sample) {
        String next = app.nodes();
        if (!next.equals(tree)) treeSince = elapsed;
        tree = next;
        sample = elapsed + 20;
        if (elapsed - treeSince >= treeQuiet) return finish("settled by tree in " + elapsed + " ms", app);
      }
      if (elapsed < max) return false;
      result = "error: not settled after " + elapsed + " ms: " + (app.commands.scriptBusy() ? "input queued" : busy ? "a frame or callback is due" : "quiet interval incomplete");
    }
    return finish(result, app);
  }

  /** Synchronously drives the app loop until settled or timed out, used by {@code --snapshot}. */
  static String waitFor(Framework app, int maxMs, int quietMs, int horizonMs) throws InterruptedException {
    Control.Request req = new Control.Request("settle " + maxMs + " " + quietMs + " " + horizonMs);
    Settle settle = new Settle(req, false, req.line(), app.frames());
    while (!app.finished()) {
      app.vm.threads.checkFailure();
      app.turn();
      if (app.finished() || settle.done(app)) break;
      long waitNs = Math.min(app.nextDelayNanos(), 8_000_000L);
      if (waitNs > 0) Thread.sleep(Math.max(1L, waitNs / 1_000_000L));
    }
    return req.answer().getNow("error: app finished before settling");
  }

  private boolean finish(String result, Framework app) {
    String prefix = !checked ? "" : result.startsWith("error:") ? "failed " : "ok ";
    request.answer().complete(prefix + result + (app.behind.away ? " (app in background: home)" : ""));
    return true;
  }
}
