package dev.apksim;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.time.DateTimeException;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.Locale;
import java.util.Set;

/**
 * How `adb logcat` prints a line (issue 880), as AOSP's logcat does (liblog's logprint.cpp and log_read.h).
 *
 * <p>Text: `-v brief|process|tag|thread|raw|time|threadtime|long` (threadtime the default) with the modifiers `epoch`
 * (seconds since 1970 in place of the date, right-aligned in 19 columns as logprint's "%19lld"), `usec`, `nsec`, `uid`
 * (the app's uid before the pid: its user name, `u0_a1`, when that has at most 5 characters as getpwuid gives it on a
 * device, else the number; `UID:` before the pid, `UID ` in threadtime), `year`, `zone` (the zone's offset after the
 * time, ` +0100`; each `zone` toggles it) and a time zone's name (`UTC`, `Europe/Paris`: the time in that zone, and the
 * offset toggled, as logprint's TzSetter). Android Studio's Logcat window reads `logcat -v long -v epoch`: a header
 * `[ SECONDS.MMM   PID:  TID L/TAG      ]`, the message, and a blank line. Numbers are ASCII whatever the device's
 * locale (Locale.ROOT): tools parse them.
 *
 * <p>Binary (`-B`, `--binary`): one `logger_entry` per line, little-endian, version 4 of the header (28 bytes: len u16,
 * hdr_size u16 = 28, pid i32, tid u32, sec u32, nsec u32, lid u32, uid u32), then the payload: the priority byte
 * (VERBOSE 2 to FATAL 7), the tag and the message, each ending in NUL; `len` counts the payload, at most 4068 bytes
 * (LOGGER_ENTRY_MAX_PAYLOAD), a longer message cut as liblog cuts it. Every line is in the main buffer (lid 0).
 */
final class LogcatFormat {
  static final int HEADER_SIZE = 28;
  static final int MAX_PAYLOAD = 4068;
  private static final Set<String> FORMATS = Set.of("brief", "process", "tag", "thread", "raw", "time", "threadtime", "long");
  private static final Set<String> MODIFIERS = Set.of("epoch", "usec", "nsec", "uid", "year", "color", "colour", "descriptive",
      "printable", "monotonic", "zone", "default");

  private final String format;
  private final boolean epoch;
  private final boolean usec;
  private final boolean nsec;
  private final boolean uid;
  private final boolean year;
  private final boolean zoneOutput;
  private final ZoneId zone;  // null: the device's

  private LogcatFormat(String format, Set<String> mods, boolean zoneOutput, ZoneId zone) {
    this.format = format;
    this.epoch = mods.contains("epoch");
    this.usec = mods.contains("usec");
    this.nsec = mods.contains("nsec");
    this.uid = mods.contains("uid");
    this.year = mods.contains("year");
    this.zoneOutput = zoneOutput;
    this.zone = zone;
  }

  /** The zone the time column is in: one a `-v ZONE` named, else the device's (--timezone, `timezone`). */
  ZoneId zone() {
    // toZoneId: a legacy ID such as PST, which ZoneId.of refuses, is mapped.
    return zone != null ? zone : java.util.TimeZone.getDefault().toZoneId();
  }

  /** A `-v` word that names a time zone (logprint tries any unknown word as $TZ), or null. */
  static ZoneId timeZone(String word) {
    if (word.equalsIgnoreCase("utc") || word.equalsIgnoreCase("gmt")) return ZoneOffset.UTC;
    try {
      return ZoneId.of(word, ZoneId.SHORT_IDS);
    } catch (DateTimeException e) {
      return null;
    }
  }

  /** The words of one `-v`/`--format` value (`long,epoch` or `long epoch`), or null when one is unknown (the first). */
  static java.util.List<String> words(String value, String[] unknown) {
    java.util.List<String> out = new java.util.ArrayList<>();
    for (String w : value.split("[ ,]+")) {
      if (w.isEmpty()) continue;
      if (!known(w)) {
        unknown[0] = w;
        return null;
      }
      out.add(w);
    }
    return out;
  }

  /** Whether `logcat -v WORD` knows WORD (a format or a modifier). */
  static boolean known(String word) {
    return FORMATS.contains(word) || MODIFIERS.contains(word) || timeZone(word) != null;
  }

  /**
   * The format of these `-v` words: the last format named (threadtime when none), with every modifier named; `zone` and
   * a zone's name each toggle the offset (logprint's `zone_output = !zone_output`), the last zone named is used.
   */
  static LogcatFormat of(Iterable<String> words) {
    String f = "threadtime";
    Set<String> mods = new java.util.HashSet<>();
    boolean zoneOutput = false;
    ZoneId zone = null;
    for (String w : words) {
      if (FORMATS.contains(w)) {
        f = w;
      } else if (w.equals("zone")) {
        zoneOutput = !zoneOutput;
      } else if (MODIFIERS.contains(w)) {
        mods.add(w);
      } else {
        ZoneId z = timeZone(w);
        if (z != null) {
          zone = z;
          zoneOutput = !zoneOutput;
        }
      }
    }
    return new LogcatFormat(f, mods, zoneOutput, zone);
  }

  /** One line as logcat prints it in this format, its end of line included. */
  String text(AdbLog.Line l, long pid, int appUid) {
    String u = uid ? uidColumn(appUid) : "";
    String tag = l.tag();
    char p = l.level();
    String msg = l.msg();
    return switch (format) {
      case "brief" -> String.format(Locale.ROOT, "%c/%-8s(%s%5d): %s\n", p, tag, u, pid, msg);
      case "process" -> String.format(Locale.ROOT, "%c(%s%5d) %s  (%s)\n", p, u, pid, msg, tag);
      case "tag" -> String.format(Locale.ROOT, "%c/%-8s: %s\n", p, tag, msg);
      case "thread" -> String.format(Locale.ROOT, "%c(%s%5d:%5d) %s\n", p, u, pid, l.tid(), msg);
      case "raw" -> msg + "\n";
      case "time" -> String.format(Locale.ROOT, "%s %c/%-8s(%s%5d): %s\n", time(l), p, tag, u, pid, msg);
      case "long" -> String.format(Locale.ROOT, "[ %s %s%5d:%5d %c/%-8s ]\n%s\n\n", time(l), u, pid, l.tid(), p, tag, msg);
      // threadtime: the uid's colon becomes a space (logprint: `*strchr(uid, ':') = ' '`)
      default -> String.format(Locale.ROOT, "%s %s%5d %5d %c %-8s: %s\n", time(l), u.replace(':', ' '), pid, l.tid(), p, tag, msg);
    };
  }

  /** logprint's uid column: the user name getpwuid gives (u0_a1) when it has at most 5 characters, else the number. */
  static String uidColumn(int uid) {
    String name = userName(uid);
    return name != null && name.length() <= 5 ? String.format(Locale.ROOT, "%5s:", name) : String.format(Locale.ROOT, "%5d:", uid);
  }

  /** bionic's getpwuid name for an app (u0_a1) or isolated (u0_i1) uid; null for others (apksim logs only the app's). */
  private static String userName(int uid) {
    int user = uid / 100_000;
    int appId = uid % 100_000;
    if (appId >= 10_000 && appId < 20_000) return "u" + user + "_a" + (appId - 10_000);
    if (appId >= 90_000 && appId < 100_000) return "u" + user + "_i" + (appId - 90_000);
    return null;
  }

  private static final DateTimeFormatter DATE = DateTimeFormatter.ofPattern("MM-dd HH:mm:ss", Locale.ROOT);
  private static final DateTimeFormatter YEAR_DATE = DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm:ss", Locale.ROOT);
  private static final DateTimeFormatter OFFSET = DateTimeFormatter.ofPattern(" xx", Locale.ROOT);  // strftime's " %z"

  /**
   * The time column: `MM-dd HH:mm:ss.mmm` in the device's zone or the one named (`yyyy-` first with `year`, ` +hhmm`
   * after with `zone`), or epoch seconds (never with an offset, as logprint).
   */
  private String time(AdbLog.Line l) {
    long secs = Math.floorDiv(l.epochNanos(), 1_000_000_000L);
    long ns = Math.floorMod(l.epochNanos(), 1_000_000_000L);
    String base;
    String offset = "";
    if (epoch) {
      base = String.format(Locale.ROOT, "%19d", secs);
    } else {
      java.time.ZonedDateTime t = Instant.ofEpochSecond(secs).atZone(zone());
      base = (year ? YEAR_DATE : DATE).format(t);
      if (zoneOutput) offset = OFFSET.format(t);
    }
    if (nsec) return base + String.format(Locale.ROOT, ".%09d", ns) + offset;
    if (usec) return base + String.format(Locale.ROOT, ".%06d", ns / 1000) + offset;
    return base + String.format(Locale.ROOT, ".%03d", ns / 1_000_000) + offset;
  }

  /** One line as a `logger_entry` (v4) record, for `logcat -B`. */
  static byte[] binary(AdbLog.Line l, long pid, int appUid) {
    byte[] tag = l.tag().getBytes(StandardCharsets.UTF_8);
    byte[] msg = l.msg().getBytes(StandardCharsets.UTF_8);
    // Room for the priority, the tag's NUL and the message's NUL is kept: a tag that would leave none is cut first.
    if (tag.length > MAX_PAYLOAD - 3) tag = java.util.Arrays.copyOf(tag, utf8Cut(tag, MAX_PAYLOAD - 3));
    int room = MAX_PAYLOAD - 1 - tag.length - 1 - 1;
    if (msg.length > room) msg = java.util.Arrays.copyOf(msg, utf8Cut(msg, room));
    int len = 1 + tag.length + 1 + msg.length + 1;
    ByteBuffer b = ByteBuffer.allocate(HEADER_SIZE + len).order(ByteOrder.LITTLE_ENDIAN);
    long secs = Math.floorDiv(l.epochNanos(), 1_000_000_000L);
    b.putShort((short) len).putShort((short) HEADER_SIZE);
    b.putInt((int) pid).putInt((int) l.tid());
    b.putInt((int) secs).putInt((int) Math.floorMod(l.epochNanos(), 1_000_000_000L));
    b.putInt(0);  // LOG_ID_MAIN
    b.putInt(appUid);
    b.put((byte) priority(l.level()));
    b.put(tag).put((byte) 0).put(msg).put((byte) 0);
    return b.array();
  }

  /** android_LogPriority: VERBOSE 2, DEBUG 3, INFO 4, WARN 5, ERROR 6, FATAL 7. */
  static int priority(char level) {
    int i = "VDIWEF".indexOf(level == 'A' ? 'F' : level);
    return i < 0 ? 4 : i + 2;
  }

  /** The longest prefix of at most n bytes that does not end inside a UTF-8 sequence. */
  private static int utf8Cut(byte[] s, int n) {
    int i = n;
    while (i > 0 && (s[i] & 0xC0) == 0x80) i--;
    return i;
  }
}
