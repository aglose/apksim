package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.time.DateTimeException;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.temporal.IsoFields;
import java.util.Locale;
import java.util.TimeZone;
import java.util.concurrent.TimeUnit;

/** time.h: struct tm, its text and the calls that sleep. */
final class ArmTime {
  private final ArmLibc libc;
  private final ArmRuntime rt;
  private final ArmMemory mem;

  ArmTime(ArmLibc libc, ArmRuntime rt) {
    this.libc = libc;
    this.rt = rt;
    mem = rt.mem;
  }

  String zone(boolean daylight) { return TimeZone.getDefault().getDisplayName(daylight, TimeZone.SHORT, Locale.US); }

  private long put(long tm, ZonedDateTime time) {
    ZoneId zone = time.getZone();
    boolean dst = zone.getRules().isDaylightSavings(time.toInstant());
    int[] fields = {time.getSecond(), time.getMinute(), time.getHour(), time.getDayOfMonth(), time.getMonthValue() - 1,
        time.getYear() - 1900, time.getDayOfWeek().getValue() % 7, time.getDayOfYear() - 1, dst ? 1 : 0};
    for (int i = 0; i < fields.length; i++) mem.write(tm + 4L * i, 4, fields[i]);
    mem.write(tm + 40, 8, time.getOffset().getTotalSeconds());
    mem.write(tm + 48, 8, libc.literal(TimeZone.getTimeZone(zone).getDisplayName(dst, TimeZone.SHORT, Locale.US)));
    return tm;
  }

  private int field(long tm, int index) { return (int) mem.read(tm + 4L * index, 4); }

  // The fields may lie outside their ranges. Seconds are added last, across any change of offset.
  private LocalDateTime get(long tm) {
    long months = field(tm, 5) * 12L + field(tm, 4);
    return LocalDateTime.of(1900, 1, 1, 0, 0).plusMonths(months).plusDays(field(tm, 3) - 1L).plusHours(field(tm, 2))
        .plusMinutes(field(tm, 1)).plusSeconds(field(tm, 0));
  }

  // nl_item numbers in Android's langinfo.h. The C locale has English names and no grouping.
  private static final String[] ITEMS = {
      "", "UTF-8", "%F %T %z", "%F", "%T", "%I:%M:%S %p", "AM", "PM",
      "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
      "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat",
      "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December",
      "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
  };

  private static String item(int id) {
    return switch (id) {
      case 51 -> ".";
      case 53 -> "^[yY]";
      case 54 -> "^[nN]";
      default -> id >= 0 && id < ITEMS.length ? ITEMS[id] : "";
    };
  }

  // Parse only fields the pattern names. A successful result points at the first unconsumed byte.
  private long parse(long start, String pattern, long tm) {
    String in = mem.string(start);
    int at = parse(in, 0, pattern, tm);
    return at < 0 ? 0 : start + in.substring(0, at).getBytes(StandardCharsets.UTF_8).length;
  }

  private int parse(String in, int at, String pattern, long tm) {
    for (int i = 0; i < pattern.length(); i++) {
      char c = pattern.charAt(i);
      if (ArmFormat.space(c)) {
        while (at < in.length() && ArmFormat.space(in.charAt(at))) at++;
        continue;
      }
      if (c != '%') {
        if (at == in.length() || in.charAt(at++) != c) return -1;
        continue;
      }
      if (++i == pattern.length()) return -1;
      c = pattern.charAt(i);
      if (c == '%') {
        if (at == in.length() || in.charAt(at++) != '%') return -1;
        continue;
      }
      while (at < in.length() && ArmFormat.space(in.charAt(at))) at++;
      if (c == 'n' || c == 't') continue;
      String composite = switch (c) {
        case 'c' -> "%a %b %e %H:%M:%S %Y";
        case 'D', 'x' -> "%m/%d/%y";
        case 'F' -> "%Y-%m-%d";
        case 'R' -> "%H:%M";
        case 'T', 'X' -> "%H:%M:%S";
        default -> null;
      };
      if (composite != null) {
        at = parse(in, at, composite, tm);
        if (at < 0) return -1;
        continue;
      }
      if ("aAbBh".indexOf(c) >= 0) {
        boolean day = c == 'a' || c == 'A';
        int first = day ? 8 : 22, count = day ? 7 : 12, k = 0;
        while (k < count * 2 && !in.regionMatches(true, at, ITEMS[first + k], 0, ITEMS[first + k].length())) k++;
        if (k == count * 2) return -1;
        at += ITEMS[first + k].length();
        mem.write(tm + (day ? 24 : 16), 4, k % count);
        continue;
      }
      int field = switch (c) {
        case 'S' -> 0;
        case 'M' -> 1;
        case 'H', 'k' -> 2;
        case 'd', 'e' -> 3;
        case 'm' -> 4;
        case 'Y', 'y' -> 5;
        case 'w' -> 6;
        case 'j' -> 7;
        default -> -1;
      };
      if (field < 0) return -1;
      int max = switch (field) {
        case 0 -> 60;
        case 1 -> 59;
        case 2 -> 23;
        case 3 -> 31;
        case 4 -> 12;
        case 5 -> c == 'Y' ? 9999 : 99;
        case 6 -> 6;
        default -> 366;
      };
      int value = 0, begin = at;
      for (int digits = max; digits > 0 && at < in.length(); digits /= 10) {
        int d = in.charAt(at) - '0';
        if (d < 0 || d > 9) break;
        value = value * 10 + d;
        at++;
      }
      if (at == begin || value > max || value == 0 && (field == 3 || field == 4 || field == 7)) return -1;
      if (field == 4 || field == 7) value--;
      if (c == 'Y') value -= 1900;
      if (c == 'y' && value < 69) value += 100;
      mem.write(tm + 4L * field, 4, value);
    }
    return at;
  }

  private String format(String pattern, long tm) {
    LocalDateTime t = get(tm);
    int weekday = field(tm, 6), hour12 = (t.getHour() + 11) % 12 + 1;
    long offset = mem.read(tm + 40, 8), label = mem.read(tm + 48, 8);
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < pattern.length(); i++) {
      char c = pattern.charAt(i);
      if (c != '%' || i + 1 == pattern.length()) { out.append(c); continue; }
      c = pattern.charAt(++i);
      boolean plain = c == '-';
      while ("_-0^#EO".indexOf(c) >= 0 && i + 1 < pattern.length()) c = pattern.charAt(++i);
      switch (c) {
        case 'a' -> out.append(item(15 + weekday));
        case 'A' -> out.append(item(8 + weekday));
        case 'b', 'h' -> out.append(item(34 + t.getMonthValue() - 1));
        case 'B' -> out.append(item(22 + t.getMonthValue() - 1));
        case 'c' -> out.append(format("%a %b %e %H:%M:%S %Y", tm));
        case 'C' -> out.append(String.format(Locale.ROOT, "%02d", t.getYear() / 100));
        case 'd' -> out.append(plain ? "" + t.getDayOfMonth() : String.format(Locale.ROOT, "%02d", t.getDayOfMonth()));
        case 'D', 'x' -> out.append(format("%m/%d/%y", tm));
        case 'e' -> out.append(String.format(Locale.ROOT, "%2d", t.getDayOfMonth()));
        case 'F' -> out.append(format("%Y-%m-%d", tm));
        case 'g' -> out.append(String.format(Locale.ROOT, "%02d", t.get(IsoFields.WEEK_BASED_YEAR) % 100));
        case 'G' -> out.append(t.get(IsoFields.WEEK_BASED_YEAR));
        case 'H' -> out.append(plain ? "" + t.getHour() : String.format(Locale.ROOT, "%02d", t.getHour()));
        case 'I' -> out.append(plain ? "" + hour12 : String.format(Locale.ROOT, "%02d", hour12));
        case 'j' -> out.append(String.format(Locale.ROOT, "%03d", t.getDayOfYear()));
        case 'k' -> out.append(String.format(Locale.ROOT, "%2d", t.getHour()));
        case 'l' -> out.append(String.format(Locale.ROOT, "%2d", hour12));
        case 'm' -> out.append(plain ? "" + t.getMonthValue() : String.format(Locale.ROOT, "%02d", t.getMonthValue()));
        case 'M' -> out.append(String.format(Locale.ROOT, "%02d", t.getMinute()));
        case 'n' -> out.append('\n');
        case 'p' -> out.append(t.getHour() < 12 ? "AM" : "PM");
        case 'P' -> out.append(t.getHour() < 12 ? "am" : "pm");
        case 'r' -> out.append(format("%I:%M:%S %p", tm));
        case 'R' -> out.append(format("%H:%M", tm));
        case 's' -> out.append(t.toEpochSecond(ZoneOffset.ofTotalSeconds((int) offset)));
        case 'S' -> out.append(String.format(Locale.ROOT, "%02d", t.getSecond()));
        case 't' -> out.append('\t');
        case 'T', 'X' -> out.append(format("%H:%M:%S", tm));
        case 'u' -> out.append(t.getDayOfWeek().getValue());
        case 'U' -> out.append(String.format(Locale.ROOT, "%02d", (t.getDayOfYear() + 6 - weekday) / 7));
        case 'V' -> out.append(String.format(Locale.ROOT, "%02d", t.get(IsoFields.WEEK_OF_WEEK_BASED_YEAR)));
        case 'w' -> out.append(weekday);
        case 'W' -> out.append(String.format(Locale.ROOT, "%02d", (t.getDayOfYear() + 6 - (weekday + 6) % 7) / 7));
        case 'y' -> out.append(String.format(Locale.ROOT, "%02d", Math.floorMod(t.getYear(), 100)));
        case 'Y' -> out.append(t.getYear());
        case 'z' -> out.append(offset < 0 ? '-' : '+').append(String.format(Locale.ROOT, "%04d", Math.abs(offset) / 3600 * 100 + Math.abs(offset) / 60 % 60));
        case 'Z' -> out.append(label == 0 ? "" : mem.string(label, 64));
        case '%' -> out.append('%');
        default -> throw new UnsupportedOperationException("ARM64 strftime %" + c);
      }
    }
    return out.toString();
  }

  /** Sleeps through Java's interrupts, which are not signals. False once the VM has closed. */
  private void sleep(long ns) {
    long end = System.nanoTime() + ns;
    boolean interrupted = false;
    try {
      for (long left; (left = end - System.nanoTime()) > 0;) {
        try { TimeUnit.NANOSECONDS.sleep(left); }
        catch (InterruptedException e) {
          interrupted = true;
          if (rt.vm.threads.closed) throw new java.util.concurrent.CancellationException("guest VM has closed");
        }
      }
    } finally { if (interrupted) Thread.currentThread().interrupt(); }
  }

  static int threadClock(int tid) { return (~tid << 3) | 6; }

  long now(int id) {
    if (id < 0 && (id & 7) == 6) {
      int tid = ~id >>> 3;
      if (tid == rt.vm.threads.tid()) return ArmLooper.clock(3);
      GuestThreads.State thread = rt.vm.threads.findByTid(tid);
      return thread == null ? -1 : ArtProc.threadCpuNanos(thread);
    }
    return switch (id) {
      case 0, 1, 2, 3, 4, 5, 6, 7, 9 -> ArmLooper.clock(id);
      default -> -1;
    };
  }

  // Linux POSIX timers. SIGEV_NONE needs only a clock query. A SIGEV_THREAD_ID
  // timer stores the guest pthread identity so a reused TID cannot inherit it.
  private static final class Timer {
    final int clock, signal;
    final long target, value;
    long due, interval;
    Timer(int clock, long target, int signal, long value) {
      this.clock = clock;
      this.target = target;
      this.signal = signal;
      this.value = value;
    }
    long remaining(long now) {
      if (due == 0) return 0;
      if (due > now) return due - now;
      return interval == 0 ? 0 : interval - (now - due) % interval;
    }
  }
  private final java.util.Map<Integer, Timer> timers = new java.util.HashMap<>();

  private boolean running;

  synchronized void threadEnded(long thread) {
    if (!running) return;
    for (Timer t : timers.values()) if (t.target == thread) t.due = 0;
    notifyAll();
  }

  // One VM-managed worker while there are armed notifications. It sleeps on
  // the nearest deadline and rechecks clocks that can advance at a different rate.
  private synchronized void notifications() {
    try {
      while (!rt.vm.threads.closed) {
        long delay = Long.MAX_VALUE;
        for (var entry : timers.entrySet()) {
          Timer t = entry.getValue();
          if (t.target == 0 || t.due == 0) continue;
          long now = now(t.clock);
          if (now < 0) { t.due = 0; continue; }
          if (now >= t.due) {
            int missed = t.interval == 0 ? 0 : (int) Math.min(Integer.MAX_VALUE, (now - t.due) / t.interval);
            long next = t.remaining(now);
            t.due = next == 0 ? 0 : now + Math.min(next, Long.MAX_VALUE - now);
            if (rt.signals.send(t.target, t.signal, new ArmSignals.TimerEvent(entry.getKey(), missed, t.value)) != 0)
              t.due = 0; // target exited
          }
          if (t.due != 0) {
            long left = t.due - now;
            if (t.clock <= 0 || t.clock == 2) left = Math.min(left, 50_000_000L);
            delay = Math.min(delay, left);
          }
        }
        if (delay == Long.MAX_VALUE) return;
        TimeUnit.NANOSECONDS.timedWait(this, Math.max(1_000_000L, delay));
      }
    } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
    finally { running = false; }
  }

  long timer(int syscall, long[] x) { return timer(syscall, x, 4); }

  private synchronized long timer(int syscall, long[] x, int width) {
    try { return updateTimer(syscall, x, width); }
    catch (ArmMemory.Fault fault) { return -14; }
  }

  private long updateTimer(int syscall, long[] x, int width) {
    int id = (int) x[0];
    if (syscall == 107) { // timer_create
      if (x[2] == 0) return -14;
      if (x[1] == 0) return -95;
      int notify = (int) mem.read(x[1] + 12, 4), signal = 0;
      long target = 0, value = 0;
      if (notify == 4 && rt.host == null) { // SIGEV_THREAD_ID in the interpreter
        signal = (int) mem.read(x[1] + 8, 4);
        int tid = (int) mem.read(x[1] + 16, 4);
        if (signal < 1 || signal > 64 || tid <= 0) return -22;
        target = rt.signals.pthread(tid);
        if (target == 0) return -22;
        value = mem.read(x[1], 8);
      } else if (notify != 1) return -95; // SIGEV_NONE
      if (id == 3) id = threadClock(rt.vm.threads.tid());
      if (now(id) < 0) return -22;
      if (timers.size() >= 1024) return -11;
      int key = 1;
      while (timers.containsKey(key)) key++;
      mem.write(x[2], width, key);
      timers.put(key, new Timer(id, target, signal, value));
      return 0;
    }
    Timer t = timers.get(id);
    if (t == null) return -22;
    if (syscall == 111) { timers.remove(id); notifyAll(); return 0; }
    long now = now(t.clock);
    if (now < 0) return -22;
    long interval = 0, due = 0, old = x[1];
    if (syscall == 110) { // timer_settime
      if (x[2] == 0) return -14;
      if ((x[1] & ~1L) != 0) return -22;
      interval = libc.looper.timespec(x[2]);
      due = libc.looper.timespec(x[2] + 16);
      if (interval < 0 || due < 0) return -22;
      if (due != 0 && x[1] == 0) due += Math.min(now, Long.MAX_VALUE - due);
      old = x[3];
    } else if (old == 0) return -14;
    if (old != 0) {
      libc.looper.putTime(old, t.interval);
      libc.looper.putTime(old + 16, t.remaining(now));
    }
    if (syscall == 110) {
      if (due != 0 && t.target != 0 && rt.signals.send(t.target, 0, 0) != 0) return -3;
      if (due != 0 && t.target != 0 && !running) {
        try { rt.vm.threads.serviceWorker("POSIX timers", this::notifications).start(); }
        catch (java.util.concurrent.RejectedExecutionException | OutOfMemoryError e) { return -11; }
        running = true;
      }
      t.interval = interval;
      t.due = due;
      notifyAll();
    }
    return 0;
  }

  ArmImport bind(String name) {
    ArmMemory m = mem;
    return switch (name) {
      case "timer_create", "timer_settime", "timer_gettime", "timer_delete" -> (cpu, s) -> {
        // Bionic's timer_t is pointer-sized. The kernel writes a 32-bit timer ID.
        int op = switch (name) {
          case "timer_create" -> 107;
          case "timer_gettime" -> 108;
          case "timer_settime" -> 110;
          default -> 111;
        };
        long result = timer(op, cpu.x, 8);
        if (result < 0) { libc.errno(cpu, (int) -result); return -1; }
        return result;
      };
      case "time" -> (cpu, s) -> {
        long now = Math.floorDiv(System.currentTimeMillis(), 1000);
        if (cpu.x[0] != 0) m.write(cpu.x[0], 8, now);
        return now;
      };
      case "gettimeofday" -> (cpu, s) -> {
        long now = System.currentTimeMillis();
        if (cpu.x[0] != 0) {
          m.write(cpu.x[0], 8, Math.floorDiv(now, 1000));
          m.write(cpu.x[0] + 8, 8, Math.floorMod(now, 1000) * 1000L);
        }
        if (cpu.x[1] != 0) m.write(cpu.x[1], 8, 0); // obsolete timezone, UTC
        return 0;
      };
      case "clock" -> (cpu, s) -> Stats.cpuMillis() * 1000;
      case "difftime" -> (cpu, s) -> ArmMath.result(cpu, cpu.x[0] - cpu.x[1], false);
      case "nanosleep" -> (cpu, s) -> {
        long ns = libc.looper.timespec(cpu.x[0]);
        if (ns < 0) { libc.errno(cpu, 22); return -1; }
        sleep(ns);
        return 0;
      };
      case "clock_gettime", "clock_getres" -> (cpu, s) -> {
        long ns = now((int) cpu.x[0]);
        if (ns < 0) { libc.errno(cpu, 22); return -1; }
        boolean resolution = name.equals("clock_getres");
        if (!resolution && cpu.x[1] == 0) { libc.errno(cpu, 14); return -1; }
        if (cpu.x[1] != 0) libc.looper.putTime(cpu.x[1], resolution ? 1 : ns);
        return 0;
      };
      case "clock_nanosleep" -> (cpu, s) -> {
        int clock = (int) cpu.x[0];
        if (clock == 3 || clock == threadClock(s.tid)) return 22;
        if (clock < 0) return now(clock) < 0 ? 22 : 95;
        long ns = libc.looper.timespec(cpu.x[2]);
        if (ns < 0) return 22;
        sleep((cpu.x[1] & 1) != 0 ? ns - ArmLooper.clock((int) cpu.x[0]) : ns);
        return 0;
      };
      case "usleep" -> (cpu, s) -> { sleep((cpu.x[0] & 0xffffffffL) * 1000); return 0; };
      case "sleep" -> (cpu, s) -> { sleep((cpu.x[0] & 0xffffffffL) * 1_000_000_000); return 0; };
      case "localtime", "gmtime", "localtime_r", "gmtime_r" -> (cpu, s) -> {
        // Each thread has room for one struct tm between its JNIEnv and ELF TLS metadata.
        long to = name.endsWith("_r") ? cpu.x[1] : cpu.tls + 160;
        try { return put(to, Instant.ofEpochSecond(m.read(cpu.x[0], 8)).atZone(name.startsWith("gmtime") ? ZoneId.of("UTC") : ZoneId.systemDefault())); }
        catch (DateTimeException e) { libc.errno(cpu, 75); return 0; }
      };
      case "mktime", "timelocal", "timegm" -> (cpu, s) -> {
        ZoneId zone = name.equals("timegm") ? ZoneId.of("UTC") : ZoneId.systemDefault();
        LocalDateTime local = get(cpu.x[0]);
        ZonedDateTime time = local.atZone(zone);
        int dst = field(cpu.x[0], 8);
        if (dst == 0) time = time.withLaterOffsetAtOverlap(); else if (dst > 0) time = time.withEarlierOffsetAtOverlap();
        put(cpu.x[0], time);
        return time.toEpochSecond();
      };
      case "nl_langinfo", "nl_langinfo_l" -> (cpu, s) -> libc.literal(item((int) cpu.x[0]));
      case "strptime", "strptime_l" -> (cpu, s) -> parse(cpu.x[0], m.string(cpu.x[1], 4096), cpu.x[2]);
      case "strftime", "strftime_l" -> (cpu, s) -> {
        byte[] text = format(m.string(cpu.x[2], 4096), cpu.x[3]).getBytes(StandardCharsets.UTF_8);
        if (text.length >= cpu.x[1]) return 0;
        m.put(cpu.x[0], text);
        m.write(cpu.x[0] + text.length, 1, 0);
        return text.length;
      };
      case "asctime_r", "ctime_r" -> (cpu, s) -> {
        long tm = name.equals("ctime_r") ? put(cpu.tls + 160, Instant.ofEpochSecond(m.read(cpu.x[0], 8)).atZone(ZoneId.systemDefault())) : cpu.x[0];
        m.put(cpu.x[1], (format("%a %b %e %H:%M:%S %Y", tm) + "\n\0").getBytes(StandardCharsets.UTF_8));
        return cpu.x[1];
      };
      case "tzset" -> (cpu, s) -> 0; // the zone is read each time
      default -> null;
    };
  }
}
