package dev.apksim.client;

import java.time.Instant;

/**
 * One line of the app's log, as {@code adb logcat} would show it. A message with line breaks, such as a stack trace,
 * comes as a line for each.
 *
 * @param level V, D, I, W, E or F
 * @param time when it was logged
 * @param thread the ID of the thread that logged it
 * @param tag its tag
 * @param message its text
 */
public record ApksimLogLine(char level, Instant time, long thread, String tag, String message) {

  /** Of a {@code logwatch} line: LEVEL NANOS TID TAG, a tab, MESSAGE. */
  static ApksimLogLine parse(String line) {
    String[] words = line.split(" ", 4);
    long nanos = Long.parseLong(words[1]);
    int tab = words[3].indexOf('\t');
    return new ApksimLogLine(words[0].charAt(0), Instant.ofEpochSecond(Math.floorDiv(nanos, 1_000_000_000L), Math.floorMod(nanos, 1_000_000_000L)),
        Long.parseLong(words[2]), unescape(words[3].substring(0, tab)), unescape(words[3].substring(tab + 1)));
  }

  private static String unescape(String s) {
    if (s.indexOf('\\') < 0) return s;
    StringBuilder b = new StringBuilder(s.length());
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      if (c != '\\' || i + 1 == s.length()) {
        b.append(c);
        continue;
      }
      char escaped = s.charAt(++i);
      b.append(escaped == 't' ? '\t' : escaped == 'n' ? '\n' : escaped == 'r' ? '\r' : escaped);
    }
    return b.toString();
  }
}
