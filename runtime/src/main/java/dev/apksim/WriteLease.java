package dev.apksim;

import java.util.UUID;

/** Cooperative writer exclusion at control command admission. A lease survives a short-lived ctl.py connection. */
final class WriteLease {
  static final long IDLE = 600_000_000_000L;
  private String owner;
  private long last;

  /** One per authenticated connection. Never forwarded to Host, recorded or printed in the control log. */
  static final class Client {
    private String id;
  }

  /** null admits the command. Already admitted work (including a gesture in flight) may finish after takeover. */
  synchronized String admit(Client client, String[] a) {
    return admit(client, a, System.nanoTime());
  }

  String admit(Client client, String[] a, long now) {
    if (owner != null && now - last >= IDLE) owner = null;
    boolean mine = owner != null && owner.equals(client.id);
    if (a[0].equals("claim")) {
      if (a.length == 2 && a[1].equals("status")) return owner == null ? "free" : mine ? "owned" : "busy";
      if (a.length == 2 && a[1].equals("release")) {
        if (!mine) return Answers.failed("error: no write lease on this connection");
        owner = null;
        return "ok";
      }
      if (a.length == 3 && a[1].equals("use")) {
        if (!a[2].equals(owner)) return Answers.failed("error: invalid or expired write lease");
        client.id = owner;
        last = now;
        return "ok";
      }
      boolean force = a.length == 2 && a[1].equals("--force");
      if (a.length != 1 && !force) return Answers.failed("error: usage: claim [--force | status | release | use ID]");
      if (owner != null && !mine && !force) return Answers.failed(BUSY);
      if (!mine || force) owner = UUID.randomUUID().toString();
      client.id = owner;
      last = now;
      return "ok " + owner;
    }
    if (mine) last = now;
    return owner == null || mine || readOnly(a) ? null : Answers.failed(BUSY);
  }

  private static final String BUSY = "error: write lease held by another client (claim --force to take over)";

  // Default to a write. In particular, ui names, network rule and tabshell must not slip through as reads.
  private static boolean readOnly(String[] a) {
    String sub = a.length > 1 ? a[1] : "";
    return switch (a[0]) {
      case "ping", "nodes", "shot", "wshot", "activity", "stack", "windows", "viewtree", "ui-tree",
          "stats", "config", "info", "display", "insets", "slop", "shaders", "services", "alarms" -> true;
      case "ui" -> switch (sub) {
        case "", "rev", "stats", "tree", "at", "node", "find" -> true;
        default -> false;
      };
      case "events", "what-happened" -> !sub.equals("on") && !sub.equals("off");
      case "mode" -> a.length == 2 && sub.equals("cursor");
      case "network" -> a.length == 1 || a.length == 2 && (sub.equals("failures") || sub.equals("status"));
      case "notifications" -> a.length == 1 || sub.equals("actions") || sub.equals("ongoing") && a.length == 2;
      case "launcher" -> a.length == 1 || sub.equals("status") || sub.equals("list") || sub.equals("info");
      case "device", "window", "keyboard", "permission", "jobs", "rec", "skin", "audio",
          "video", "maxfps", "touchmode", "gaps" -> a.length == 1;
      default -> false;
    };
  }
}
