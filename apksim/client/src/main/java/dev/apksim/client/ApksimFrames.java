package dev.apksim.client;

import java.io.EOFException;
import java.io.IOException;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;

/**
 * The screen as it changes: a frame each time the app draws something new, and the current screen first (while the app is
 * in the background, the home or lock screen apksim shows instead). From {@link ApksimInstance#frames()}; any number may be open at once, and
 * each hands out its own newest frame. While none is, the app copies and encodes nothing, and keeps no buffer or thread
 * for it.
 *
 * <p>For showing the screen now, not for keeping every frame: {@link #next} gives the newest one, so a caller slower than
 * the app misses frames and never falls behind.
 */
public final class ApksimFrames implements AutoCloseable {
  /** More than any screen's JPEG: a length past it is not a frame's. */
  private static final int MAX_FRAME = 64 << 20;
  private static final int HEADER = 4 + 4 + 8 + 4;

  private final Channel channel;
  private final Supplier<String> ending;
  private ApksimFrame newest; // guarded by this, as the rest: the newest not handed out yet
  private String ended;
  private boolean closed;

  /** @param ending says why the stream ended, once it has: may wait a moment for the app's exit status */
  ApksimFrames(Channel channel, Supplier<String> ending) {
    this.channel = channel;
    this.ending = ending;
    // Always reading: frames left in the socket's buffers would be what a slow caller gets next, old by then.
    Thread reader = new Thread(this::read, "apksim-client-frames");
    reader.setDaemon(true);
    reader.start();
  }

  /**
   * The newest frame not returned before, waiting for one when there is none.
   *
   * @return null when the screen did not change within {@code timeout}; {@link Duration#ZERO} does not wait
   * @throws IOException once the stream has ended, by {@link #close} or with the app, saying which; a last frame is
   *     returned first when the app ended
   */
  public synchronized ApksimFrame next(Duration timeout) throws IOException, InterruptedException {
    long deadline = System.nanoTime() + timeout.toNanos();
    while (newest == null || closed) {
      if (closed) throw new IOException("the frame stream is closed");
      if (ended != null) throw new IOException(ended);
      long left = deadline - System.nanoTime();
      if (left <= 0) return null;
      TimeUnit.NANOSECONDS.timedWait(this, left);
    }
    ApksimFrame frame = newest;
    newest = null;
    return frame;
  }

  /**
   * Says how large the frames are shown, in pixels. Shown at about half the display's size or less, they are made that
   * much smaller (by a whole number) before they are encoded, which costs less on both sides. 0, 0 is full size again.
   * The app encodes each frame once for all its streams, at the size that the one showing it largest needs: a stream
   * that has not called this gets full size, and so do the others then.
   */
  public void viewport(int width, int height) throws IOException {
    channel.send("viewport " + width + " " + height);
  }

  /** Ends the stream and a {@link #next} that waits. The app runs on. */
  @Override
  public void close() {
    synchronized (this) {
      closed = true;
      notifyAll();
    }
    channel.close();
  }

  private void read() {
    String why = null;
    try {
      channel.waitForever();
      for (long number = 1; ; number++) {
        ApksimFrame frame = readFrame(number);
        synchronized (this) {
          newest = frame;
          notifyAll();
        }
      }
    } catch (EOFException e) {
      // The app ended, or restarted itself.
    } catch (IOException | OutOfMemoryError e) {
      why = e.getMessage(); // told to the caller: a reader that dies silently would look like a still screen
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

  /** The runtime's FrameStream describes the format; a size's upper half is the display's when the frame is smaller. */
  private ApksimFrame readFrame(long number) throws IOException {
    int length = channel.in.readInt();
    if (length < HEADER || length > MAX_FRAME) throw new IOException("not a frame: " + length + " bytes");
    int width = channel.in.readInt();
    int height = channel.in.readInt();
    long micros = channel.in.readLong();
    channel.in.readInt(); // how long encoding it took
    byte[] jpeg = new byte[length - HEADER];
    channel.in.readFully(jpeg);
    int w = width & 0xFFFF;
    int h = height & 0xFFFF;
    return new ApksimFrame(jpeg, w, h, width >>> 16 == 0 ? w : width >>> 16, height >>> 16 == 0 ? h : height >>> 16,
        Instant.EPOCH.plus(micros, ChronoUnit.MICROS), number);
  }
}
