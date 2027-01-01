package android.util;

import java.util.ArrayList;

/** Times the parts of some work, for the log. */
@Deprecated public class TimingLogger {
  private String tag, label;
  private boolean off;
  private final ArrayList<Long> times = new ArrayList<>();
  private final ArrayList<String> names = new ArrayList<>();

  public TimingLogger(String tag, String label) { reset(tag, label); }
  public void reset(String tag, String label) { this.tag = tag; this.label = label; reset(); }
  public void reset() {
    off = !Log.isLoggable(tag, Log.VERBOSE);
    times.clear();
    names.clear();
    addSplit(null);
  }
  public void addSplit(String splitLabel) {
    if (off) return;
    times.add(android.os.SystemClock.elapsedRealtime());
    names.add(splitLabel);
  }
  public void dumpToLog() {
    if (off) return;
    Log.d(tag, label + ": begin");
    for (int i = 1; i < times.size(); i++) Log.d(tag, label + ":      " + (times.get(i) - times.get(i - 1)) + " ms, " + names.get(i));
    Log.d(tag, label + ": end, " + (times.get(times.size() - 1) - times.get(0)) + " ms");
  }
}
