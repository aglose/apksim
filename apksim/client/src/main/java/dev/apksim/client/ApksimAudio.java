package dev.apksim.client;

import java.io.EOFException;
import java.io.IOException;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.ArrayDeque;
import java.util.Base64;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;

/**
 * What the app plays, as it plays it. From {@link ApksimInstance#audio()}; any number may be open at once, and each gets
 * all of it. While none is, the app copies nothing. The computer's own output is not touched: launch with
 * {@code --audio mute} to hear the app here alone.
 *
 * <p>Unlike {@link ApksimFrames} this keeps what has not been asked for yet, in order, and only drops the oldest
 * once 4 MB wait, which is 20 s of one stereo track at 48 kHz.
 */
public final class ApksimAudio implements AutoCloseable {
  /** Bytes of samples kept: an app may write many seconds at once. */
  private static final int KEPT = 4 << 20;

  private final Channel channel;
  private final Supplier<String> ending;
  private final ArrayDeque<ApksimSound> waiting = new ArrayDeque<>(); // guarded by this, as the rest
  private int bytes; // waiting
  private String ended;
  private boolean closed;

  /** @param ending says why the stream ended, once it has: may wait a moment for the app's exit status */
  ApksimAudio(Channel channel, Supplier<String> ending) {
    this.channel = channel;
    this.ending = ending;
    // Always reading: the app drops what a slow connection does not take.
    Thread reader = new Thread(this::read, "apksim-client-audio");
    reader.setDaemon(true);
    reader.start();
  }

  /**
   * The next piece of sound, waiting for one when there is none.
   *
   * @return null when nothing was played within {@code timeout}; {@link Duration#ZERO} does not wait
   * @throws IOException once the stream has ended, by {@link #close} or with the app, saying which; what had arrived is
   *     returned first when the app ended
   */
  public synchronized ApksimSound next(Duration timeout) throws IOException, InterruptedException {
    long deadline = System.nanoTime() + timeout.toNanos();
    while (waiting.isEmpty() || closed) {
      if (closed) throw new IOException("the sound stream is closed");
      if (ended != null) throw new IOException(ended);
      long left = deadline - System.nanoTime();
      if (left <= 0) return null;
      TimeUnit.NANOSECONDS.timedWait(this, left);
    }
    return first();
  }

  private ApksimSound first() {
    ApksimSound sound = waiting.removeFirst();
    bytes -= sound.pcm().length;
    return sound;
  }

  /** Ends the stream and a {@link #next} that waits. The app plays on. */
  @Override
  public void close() {
    synchronized (this) {
      closed = true;
      waiting.clear();
      notifyAll();
    }
    channel.close();
  }

  private void read() {
    String why = null;
    try {
      channel.waitForever();
      for (long number = 1; ; ) {
        String line = channel.line();
        if (!line.startsWith("u ")) continue; // a kind that a newer apksim may add
        ApksimSound sound = parse(line, number++);
        synchronized (this) {
          if (closed) return;
          waiting.addLast(sound);
          bytes += sound.pcm().length;
          while (bytes > KEPT && waiting.size() > 1) first();
          notifyAll();
        }
      }
    } catch (EOFException e) {
      // The app ended, or restarted itself.
    } catch (IOException | RuntimeException | OutOfMemoryError e) {
      why = e.toString(); // told to the caller: a reader that dies silently would look like an app that is silent
    }
    channel.close();
    synchronized (this) {
      if (closed) return;
    }
    String reason = ending.get() + (why == null ? "" : ": " + why);
    synchronized (this) {
      ended = reason;
      notifyAll();
    }
  }

  /** {@code u PRESENTED_US TRACK RATE CHANNELS BASE64}: the runtime's AudioTap describes it. */
  private static ApksimSound parse(String line, long number) throws IOException {
    String[] parts = line.split(" ");
    if (parts.length != 6) throw new IOException("not a piece of sound: " + parts.length + " words");
    return new ApksimSound(Base64.getDecoder().decode(parts[5]), Integer.parseInt(parts[2]), Integer.parseInt(parts[3]),
        Integer.parseInt(parts[4]), Instant.EPOCH.plus(Long.parseLong(parts[1]), ChronoUnit.MICROS), number);
  }
}
