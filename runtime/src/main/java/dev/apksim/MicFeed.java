package dev.apksim;

import java.io.IOException;
import java.io.PrintWriter;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.Collections;
import java.util.List;
import java.util.Set;
import java.util.WeakHashMap;

/**
 * `micwatch`: a control connection of a program that has a sound of its own for the app's microphone, such as a test's
 * or a page's. It is told when the app records, {@code mic recording} and {@code mic idle} (the state now first), and
 * sends what the microphone hears: {@code pcm RATE BASE64}, 16-bit little-endian PCM of one channel. The app hears that instead of
 * `--mic`'s input from the first such line until {@code end} or the connection's own end; what was sent before it is still
 * heard. This process opens no sound device. Both engines use it (their Microphone classes); it needs only the JDK.
 *
 * <p>What comes is heard from then on, one piece after the other. When one is late the app's reads wait for it, {@link #LATE} at
 * most; then the app hears silence for what is missing.
 */
public final class MicFeed {
  /** The connection's lines, null at its end. */
  public interface Lines {
    String next() throws IOException;
  }

  private static final int MIN_RATE = 8_000, MAX_RATE = 192_000;
  private static final long SECOND = 1_000_000_000L;
  /** How far what comes may be behind before the app hears silence instead of waiting. */
  private static final long LATE = SECOND / 2;
  /** For an app that reads late, and for a program that sends more than it takes to say it. */
  private static final long KEPT = 10 * SECOND, AHEAD = 10 * SECOND;

  /** What is heard in a stretch of System.nanoTime(). No samples: silence, for what a program did not send in time. */
  private record Piece(long from, long to, int rate, short[] samples) {}

  // All guarded by this:
  private final List<Piece> pieces = new ArrayList<>();
  private long head;  // where the next piece begins
  private Object feeding;  // the connection whose sound is heard; null outside `pcm` and `end`
  private Object sender;  // the one that sent last, also after its end
  /** Those that run. Weak: an app may drop a recorder without stopping it. */
  private final Set<Object> recorders = Collections.newSetFromMap(new WeakHashMap<>());

  /** Told by each recorder as it starts and stops. */
  public synchronized void recording(Object recorder, boolean runs) {
    if (runs ? recorders.add(recorder) : recorders.remove(recorder)) notifyAll();
  }

  /** Serves a connection that asked for `micwatch`, until it ends. */
  public void serve(Lines in, PrintWriter out) {
    Object me = new Object();
    boolean[] over = {false};  // guarded by this
    out.println("ok micwatch");
    // On a thread of its own, so that no app waits for the program.
    Thread teller = new Thread(() -> tell(out, over), "apksim-micwatch");
    teller.setDaemon(true);
    teller.start();
    try {
      for (String line; (line = in.next()) != null; ) {
        String wrong = take(me, line.trim());
        if (wrong != null) out.println("error: micwatch: " + wrong);
      }
    } catch (IOException e) {
      // the program went away
    } finally {
      synchronized (this) {
        end(me);
        over[0] = true;
        notifyAll();
      }
    }
  }

  private void tell(PrintWriter out, boolean[] over) {
    Boolean told = null;
    try {
      while (true) {
        synchronized (this) {
          // The timeout is for a recorder that the app dropped: nobody tells of one that was collected.
          while (!over[0] && told != null && told == !recorders.isEmpty()) wait(1000);
          if (over[0]) return;
          told = !recorders.isEmpty();
        }
        out.println(told ? "mic recording" : "mic idle");
      }
    } catch (InterruptedException e) {
      // Nobody interrupts it; ending is right if someone does.
    }
  }

  /** Null, or what is wrong with the line. */
  private String take(Object from, String line) {
    if (line.isEmpty()) return null;
    if (line.equals("end")) {
      end(from);
      return null;
    }
    String[] w = line.split(" ");
    if (w.length != 3 || !w[0].equals("pcm")) return "it takes `pcm RATE BASE64` and `end`";
    int rate;
    byte[] pcm;
    try {
      rate = Integer.parseInt(w[1]);
    } catch (NumberFormatException e) {
      return "not a rate: " + w[1];
    }
    if (rate < MIN_RATE || rate > MAX_RATE) return "a rate of " + MIN_RATE + " to " + MAX_RATE + ", not " + rate;
    // No more of a long line than add() can take, before it is decoded: whole samples in whole groups of Base64.
    int most = (int) ((AHEAD + LATE) / (SECOND / 2) * rate / 6 + 1) * 8;
    String base64 = w[2].length() > most ? w[2].substring(0, most) : w[2];
    try {
      pcm = Base64.getDecoder().decode(base64);
    } catch (IllegalArgumentException e) {
      return "not Base64: " + e.getMessage();
    }
    if (pcm.length % 2 != 0) return "half a sample: " + pcm.length + " bytes";
    short[] samples = new short[pcm.length / 2];
    ByteBuffer.wrap(pcm).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(samples);
    add(from, samples, rate);
    return null;
  }

  private synchronized void end(Object from) {
    if (feeding != from) return;
    silence(System.nanoTime());
    feeding = null;
  }

  /** Keeps what was missing up to [now] as silence, whenever it is read. */
  private void silence(long now) {
    if (head - now >= 0) return;
    pieces.add(new Piece(head, now, MIN_RATE, new short[0]));
    head = now;
  }

  private synchronized void add(Object from, short[] samples, int rate) {
    long now = System.nanoTime();
    if (feeding != from) {
      if (feeding != null) silence(now);
      if (sender != from) cut(now);  // another program takes over: what the last one sent ahead is not heard
      feeding = sender = from;
      if (pieces.isEmpty() || head - now < 0) head = now;
    } else if (head - (now - LATE) < 0) {
      silence(now);
    }
    long room = (now + AHEAD - head) * rate / SECOND;
    if (samples.length == 0 || room <= 0) return;
    if (samples.length > room) samples = Arrays.copyOf(samples, (int) room);
    long to = head + samples.length * SECOND / rate;
    pieces.add(new Piece(head, to, rate, samples));
    head = to;
    int old = 0;
    while (now - pieces.get(old).to > KEPT) old++;
    pieces.subList(0, old).clear();
  }

  private void cut(long now) {
    while (!pieces.isEmpty() && pieces.get(pieces.size() - 1).from - now >= 0) pieces.remove(pieces.size() - 1);
    if (pieces.isEmpty()) return;
    Piece last = pieces.get(pieces.size() - 1);
    if (last.to - now > 0) {
      // With the sample that [now] lies in, and none of the rest, which may be long.
      int kept = (int) Math.min(last.samples.length, (now - last.from) * last.rate / SECOND + 1);
      pieces.set(pieces.size() - 1, new Piece(last.from, now, last.rate, Arrays.copyOf(last.samples, kept)));
    }
    head = pieces.get(pieces.size() - 1).to;
  }

  /** Whether a program's sound is what the microphone hears now. */
  public synchronized boolean heard() {
    return feeding != null || !pieces.isEmpty() && head - System.nanoTime() > 0;
  }

  /** Up to when a recorder can hear at [now], both of them System.nanoTime(): earlier while a program's next piece is awaited. */
  public synchronized long until(long now) {
    if (feeding == null || head - now >= 0) return now;
    return Math.max(head - now, -LATE) + now;
  }

  /**
   * Puts what a program sent over the [n] samples in [out], which hold the launch's input: the first is sample [first] at
   * [rate] of a recorder that began at [start].
   */
  public synchronized void over(short[] out, int n, long start, long first, int rate) {
    if (feeding == null && pieces.isEmpty()) return;
    int p = 0;
    for (int i = 0; i < n; i++) {
      long t = start + nanos(first + i, rate);
      while (p < pieces.size() && pieces.get(p).to - t <= 0) p++;
      if (p < pieces.size()) {
        if (pieces.get(p).from - t <= 0) out[i] = sample(p, t, rate);
      } else if (feeding != null && t - head >= 0) {
        out[i] = 0;
      }
    }
  }

  /** How long [frames] at [rate] last. */
  public static long nanos(long frames, int rate) {
    return frames / rate * SECOND + frames % rate * SECOND / rate;
  }

  /** The sound at [t] in piece [p]: between two samples, or the mean of those that one at a lower [rate] stands for. */
  private short sample(int p, long t, int rate) {
    Piece piece = pieces.get(p);
    if (piece.samples.length == 0) return 0;
    if (piece.rate > rate) return mean(p, t, t + (double) SECOND / rate);
    double from = (t - piece.from) * (double) piece.rate / SECOND;
    int i = Math.min((int) from, piece.samples.length - 1);
    int a = piece.samples[i], b = i + 1 < piece.samples.length ? piece.samples[i + 1] : first(p + 1, piece.to, a);
    return (short) Math.round(a + (b - a) * (from - i));
  }

  /** The first sample of piece [p], if it goes on at [from]; else [last], the one before. */
  private int first(int p, long from, int last) {
    if (p == pieces.size() || pieces.get(p).from != from) return last;
    short[] samples = pieces.get(p).samples;
    return samples.length == 0 ? 0 : samples[0];
  }

  /** Over the time from [t] in piece [p] to [end], each piece at its own rate. */
  private short mean(int p, long t, double end) {
    double sum = 0, time = 0;
    for (; p < pieces.size() && pieces.get(p).from < end; p++) {
      Piece piece = pieces.get(p);
      double one = (double) SECOND / piece.rate, from = Math.max(t, piece.from) - piece.from, to = Math.min(end, piece.to) - piece.from;
      time += to - from;
      for (int k = (int) (from / one); k < piece.samples.length && k * one < to; k++) {
        sum += piece.samples[k] * (Math.min(to, (k + 1) * one) - Math.max(from, k * one));
      }
    }
    return (short) Math.round(sum / time);
  }
}
