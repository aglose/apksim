package dev.apksim.art;

import java.io.IOException;
import java.text.SimpleDateFormat;
import java.util.*;

/** In-memory logcat ring for Java android.util.Log and translated native liblog lines. */
final class GuestLog {
  private static final int CAPACITY = 20_000;
  private static final String LEVELS = "VDIWEFS";

  private record Entry(char level, String tag, String msg, int pid, int tid, long wallMs) {}

  private final ArrayDeque<Entry> ring = new ArrayDeque<>(64);

  static GuestLog of(Vm vm) { return vm.state(GuestLog.class, ignored -> new GuestLog()); }

  void add(char level, String tag, String msg, int tid) {
    char c = LEVELS.indexOf(level) >= 0 ? level : 'I';
    String t = tag == null ? "" : tag;
    String text = msg == null ? "" : msg;
    if (text.endsWith("\n")) text = text.substring(0, text.length() - 1);
    long now = System.currentTimeMillis();
    int pid = Processes.pid();
    synchronized (this) {
      for (String line : text.split("\n", -1)) {
        if (ring.size() >= CAPACITY) ring.removeFirst();
        ring.addLast(new Entry(c, t, line, pid, tid, now));
      }
    }
  }

  synchronized void clear() { ring.clear(); }

  String shell(List<String> args) throws IOException {
    String format = "threadtime";
    boolean silent = false, clear = false;
    int tail = -1;
    List<String> specs = new ArrayList<>();
    for (int i = 0; i < args.size(); i++) {
      String a = args.get(i);
      switch (a) {
        case "-d" -> {}
        case "-c" -> clear = true;
        case "-s" -> silent = true;
        case "-v" -> {
          if (++i >= args.size()) throw new IOException("logcat: missing format");
          format = args.get(i);
        }
        case "-b", "-T" -> {
          if (++i >= args.size()) throw new IOException("logcat: missing argument for " + a);
        }
        case "-t" -> {
          if (++i >= args.size()) throw new IOException("logcat: missing count for -t");
          try { tail = Integer.parseInt(args.get(i)); }
          catch (NumberFormatException e) { throw new IOException("logcat: bad -t count"); }
        }
        default -> {
          if (a.startsWith("-")) throw new IOException("unsupported logcat option: " + a);
          specs.add(a);
        }
      }
    }
    if (clear) {
      clear();
      return "";
    }
    Map<String, Integer> filters = new HashMap<>();
    int fallback = silent ? priority('S') : priority('V');
    for (String spec : specs) {
      int colon = spec.lastIndexOf(':');
      String tag = colon < 0 ? spec : spec.substring(0, colon);
      int min = colon < 0 || colon == spec.length() - 1 ? priority('V') : priority(Character.toUpperCase(spec.charAt(colon + 1)));
      if (tag.equals("*")) fallback = min;
      else filters.put(tag, min);
    }
    List<Entry> snapshot;
    synchronized (this) { snapshot = new ArrayList<>(ring); }
    List<Entry> matched = new ArrayList<>();
    for (Entry e : snapshot) {
      int min = filters.getOrDefault(e.tag, fallback);
      if (priority(e.level) >= min) matched.add(e);
    }
    int from = tail >= 0 && tail < matched.size() ? matched.size() - tail : 0;
    SimpleDateFormat df = new SimpleDateFormat("MM-dd HH:mm:ss.SSS", Locale.ROOT);
    df.setTimeZone(TimeZone.getDefault());
    StringBuilder out = new StringBuilder();
    for (int i = from; i < matched.size(); i++) {
      Entry e = matched.get(i);
      switch (format) {
        case "tag" -> out.append(e.level).append('/').append(e.tag).append(": ").append(e.msg).append('\n');
        case "raw" -> out.append(e.msg).append('\n');
        case "brief" -> out.append(String.format(Locale.ROOT, "%c/%s(%5d): %s%n", e.level, e.tag, e.pid, e.msg));
        case "process" -> out.append(String.format(Locale.ROOT, "%c(%5d) %s  (%s)%n", e.level, e.pid, e.msg, e.tag));
        case "time" -> out.append(String.format(Locale.ROOT, "%s %c/%s(%5d): %s%n",
            df.format(new Date(e.wallMs)), e.level, e.tag, e.pid, e.msg));
        case "threadtime" -> out.append(String.format(Locale.ROOT, "%s %5d %5d %c %-8s: %s%n",
            df.format(new Date(e.wallMs)), e.pid, e.tid, e.level, e.tag, e.msg));
        default -> throw new IOException("unsupported logcat format: " + format);
      }
    }
    return out.toString();
  }

  private static int priority(char level) {
    int i = LEVELS.indexOf(level);
    return i < 0 ? 0 : i;
  }
}
