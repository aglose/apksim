package dev.apksim;

import java.io.IOException;
import java.util.function.BooleanSupplier;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * A pattern from outside (adb shell's grep, logcat -e), looked for in many lines. Java's matcher tries every way a pattern
 * can match, which takes hours for some, nothing interrupts it, and it recurses. So one count of the characters it reads,
 * for all lines together, says when to look at the clock and at who asked. Both engines use it.
 */
public final class TimedPattern {
  /** Why the search ended early, in words to print after the command's name. */
  public static final class Failed extends IOException {
    Failed(String message) { super(message); }
  }

  /** Thrown out of the matcher, which passes on only what is unchecked. */
  private static final class Ended extends RuntimeException {
    Ended(String why) { super(why, null, false, false); }
  }

  private final Line line = new Line();
  private final Matcher matcher;  // one for all lines: making it costs more than looking at the clock
  private final BooleanSupplier gone;
  private final long nanos = Long.getLong("apksim.patternMs", 20_000) * 1_000_000;  // set by the checks
  private long end;
  private int reads;

  /** REGEX for a search that starts now and ends once GONE says that nobody waits for it. */
  public TimedPattern(String regex, int flags, BooleanSupplier gone) {
    matcher = Pattern.compile(regex, flags).matcher(line);
    this.gone = gone;
    restart();
  }

  /** Gives the lines from here on the whole time again, for a command that waits for more of them. */
  public void restart() { end = System.nanoTime() + nanos; }

  /** Leaves out the time since BEGAN (System.nanoTime), in which the command wrote: that waits for who reads it. */
  public void leaveOut(long began) { end += System.nanoTime() - began; }

  public boolean find(String text) throws Failed {
    line.text = text;
    try {
      look();  // for the lines it reads nothing of
      return matcher.reset().find();
    } catch (Ended e) {
      throw new Failed(e.getMessage());
    } catch (StackOverflowError e) {
      throw new Failed("the pattern is too deep for a line");
    }
  }

  private void look() {
    if ((++reads & 0xfff) == 0) clock();
  }

  private void clock() {
    if (gone.getAsBoolean()) throw new Ended("stopped");  // a terminal still shows it after a Ctrl-C
    if (System.nanoTime() - end > 0) throw new Ended("the search takes too long");
  }

  private final class Line implements CharSequence {
    private String text = "";

    @Override public int length() { return text.length(); }
    @Override public CharSequence subSequence(int from, int to) { return text.subSequence(from, to); }
    @Override public String toString() { return text; }
    @Override public char charAt(int i) {
      look();
      return text.charAt(i);
    }
  }
}
