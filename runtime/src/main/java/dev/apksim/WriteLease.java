package dev.apksim;

import java.util.UUID;

/** Cooperative writer exclusion at control command admission. A lease survives a short-lived ctl.py connection. */
public final class WriteLease {
  static final long IDLE = 600_000_000_000L;
  private String owner;
  private long last;
  private static final Client MAC = new Client();
  private Client human;
  // Changes only on Host's thread. A socket admits one command at a time and waits for its reply.
  private long generation = 1;

  /** One per authenticated connection. The private lease ID never enters the command log. */
  public static final class Client {
    private String id;
    private long claimed, ticket;
  }

  /** null admits the command. Human handoffs finish on Host before acknowledging the new owner. */
  public synchronized String admit(Client client, String[] a) {
    return admit(client, a, System.nanoTime());
  }

  String admit(Client client, String[] a, long now) {
    expire(now);
    boolean mine = owner != null && owner.equals(client.id);
    client.ticket = generation;
    if (a[0].equals("claim")) {
      if (a.length == 2 && (a[1].equals("status") || a[1].equals("source"))) {
        if (human == MAC && a[1].equals("source")) return "mac";
        if (human != null) return human == client ? "owned" : "busy";
        return owner == null ? "free" : mine ? "owned" : "busy";
      }
      if (a.length == 2 && a[1].equals("human")) {
        if (human == client) return "ok";
        return human == null ? null : Answers.failed(HUMAN);
      }
      if (human != null) {
        if (human == client && a.length == 2 && a[1].equals("release")) return null;
        return Answers.failed(HUMAN);
      }
      if (a.length == 2 && a[1].equals("release")) {
        if (!mine) return Answers.failed("error: no write lease on this connection");
        owner = client.id = null;
        return "ok";
      }
      if (a.length == 3 && a[1].equals("use")) {
        if (!a[2].equals(owner)) return Answers.failed("error: invalid or expired write lease");
        client.id = owner;
        client.claimed = generation;
        last = now;
        return "ok";
      }
      boolean force = a.length == 2 && a[1].equals("--force");
      if (a.length != 1 && !force) return Answers.failed("error: usage: claim [--force | human | status | source | release | use ID]");
      if (owner != null && !mine && !force) return Answers.failed(BUSY);
      if (!mine || force) owner = UUID.randomUUID().toString();
      client.id = owner;
      client.claimed = generation;
      last = now;
      return "ok " + owner;
    }
    if (mine) last = now;
    if (readOnly(a)) {
      client.ticket = 0;
      return null;
    }
    if (human != null) return human == client ? null : Answers.failed(HUMAN);
    if (client.id != null && client.claimed != generation) return Answers.failed("error: lease lost to human input; claim again");
    return owner == null || mine ? null : Answers.failed(BUSY);
  }

  private void expire(long now) {
    if (owner != null && now - last >= IDLE) owner = null;
  }

  /** The owner shown by the window menu. Reading it does not renew an automation lease. */
  public synchronized int menuState() {
    expire(System.nanoTime());
    return human == MAC ? 3 : human != null ? 2 : owner != null ? 1 : 0;
  }

  public synchronized long generation() {
    return generation;
  }

  public synchronized boolean holding(Client client) {
    return human == client;
  }

  public boolean stale(Client client) {
    return client.ticket != 0 && client.ticket != generation;
  }

  public synchronized boolean window(boolean take) {
    if ((human == MAC) == take) return false;
    change(take ? MAC : null);
    return true;
  }

  /** Only a browser taking or releasing control gets here. The caller first rejects stale commands. */
  public synchronized void handoff(Client client, boolean take) {
    client.id = null;
    change(take ? client : null);
    client.ticket = generation;  // disconnect may enqueue release before the next command
  }

  private void change(Client next) {
    human = next;
    owner = null;
    generation++;
  }

  private static final String HUMAN = "error: write lease held by a person";

  private static final String BUSY = "error: write lease held by another client (claim --force to take over)";

  public static boolean isReadOnly(String[] a) {
    return readOnly(a);
  }

  // Default to a write. In particular, ui names, network rule and tabshell must not slip through as reads.
  private static boolean readOnly(String[] a) {
    String sub = a.length > 1 ? a[1] : "";
    return switch (a[0]) {
      case "ping", "nodes", "shot", "wshot", "activity", "stack", "windows", "viewtree", "ui-tree",
          "stats", "config", "info", "display", "insets", "slop", "shaders", "services", "alarms",
          "package", "frames", "sysbars", "renderer", "a11y" -> true;
      case "ui" -> switch (sub) {
        case "", "rev", "stats", "tree", "at", "node", "find" -> true;
        default -> false;
      };
      case "events", "what-happened" -> !sub.equals("on") && !sub.equals("off");
      case "mode" -> a.length == 2 && sub.equals("cursor");
      case "network" -> a.length == 1 || a.length == 2 && (sub.equals("failures") || sub.equals("status"));
      case "notifications" -> a.length == 1 || sub.equals("actions") || sub.equals("ongoing") && a.length == 2;
      case "launcher" -> a.length == 1 || sub.equals("status") || sub.equals("list") || sub.equals("info");
      case "keyboard" -> a.length == 1 || a.length == 2 && sub.equals("status");
      case "device", "window", "permission", "jobs", "rec", "skin", "audio",
          "video", "maxfps", "touchmode", "gaps" -> a.length == 1;
      default -> false;
    };
  }
}
