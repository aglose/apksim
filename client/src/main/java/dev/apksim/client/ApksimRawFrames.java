package dev.apksim.client;

import java.io.EOFException;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.time.Duration;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import java.util.function.Supplier;

/**
 * The screen as it changes, as {@link ApksimFrames}, but as raw pixels in memory shared with the app: for a window on this
 * computer, which would only decode the JPEGs again. From {@link ApksimInstance#rawFrames}; any number may be open at
 * once. While none is, the app copies nothing and keeps no buffer or thread for it.
 *
 * <p>The app has four buffers for each of these and never writes into one that is still in use here, so a frame is never
 * torn, and a caller slower than the app misses frames, never the last one.
 */
public final class ApksimRawFrames implements AutoCloseable {
  private final Channel channel;
  private final Path file;
  private final Supplier<String> ending;
  private ApksimRawFrame newest; // guarded by this, as the rest: the newest not handed out yet
  private ApksimRawFrame shown; // the last handed out, which the caller may still read
  private String ended;
  private boolean closed;

  /**
   * @param file what the app was told to name its files after
   * @param ending says why the stream ended, once it has: may wait a moment for the app's exit status
   */
  ApksimRawFrames(Channel channel, Path file, Supplier<String> ending) {
    this.channel = channel;
    this.file = file;
    this.ending = ending;
    // Always reading: it gives back the frames that a slow caller will not see.
    Thread reader = new Thread(this::read, "apksim-client-raw-frames");
    reader.setDaemon(true);
    reader.start();
  }

  /**
   * The newest frame not returned before, waiting for one when there is none. The frame returned before it is the app's
   * again: read nothing more from it.
   *
   * @return null when the screen did not change within {@code timeout}, and the last frame still holds;
   *     {@link Duration#ZERO} does not wait
   * @throws IOException once the stream has ended, by {@link #close} or with the app, saying which; a last frame is
   *     returned first when the app ended
   */
  public synchronized ApksimRawFrame next(Duration timeout) throws IOException, InterruptedException {
    long deadline = System.nanoTime() + timeout.toNanos();
    while (newest == null || closed) {
      if (closed) throw new IOException("the frame stream is closed");
      if (ended != null) throw new IOException(ended);
      long left = deadline - System.nanoTime();
      if (left <= 0) return null;
      TimeUnit.NANOSECONDS.timedWait(this, left);
    }
    release(shown);
    shown = newest;
    newest = null;
    return shown;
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

  private void release(ApksimRawFrame frame) {
    if (frame == null || ended != null) return;
    try {
      channel.send("r " + frame.number());
    } catch (IOException e) {
      // The app has ended: the reader finds out, and says how.
    }
  }

  private void read() {
    String why = null;
    try {
      channel.waitForever();
      ByteBuffer[] buffers = {};
      int width = 0;
      int height = 0;
      while (true) {
        // The runtime's SharedFrames describes the lines.
        String line = channel.line();
        String[] w = line.split(" ", 7);
        if (w[0].equals("s")) {
          width = Integer.parseInt(w[2]);
          height = Integer.parseInt(w[3]);
          buffers = map(Path.of(file + "." + Integer.parseInt(w[1])), width, height, Integer.parseInt(w[4]));
        } else if (w[0].equals("f")) {
          ApksimRawFrame frame = new ApksimRawFrame(view(buffers[Integer.parseInt(w[2])]), width, height,
              Instant.EPOCH.plus(Long.parseLong(w[3]), ChronoUnit.MICROS), Long.parseLong(w[1]));
          synchronized (this) {
            release(newest); // nobody saw it
            newest = frame;
            notifyAll();
          }
        }
      }
    } catch (EOFException e) {
      // The app ended, or restarted itself.
    } catch (IOException | RuntimeException | OutOfMemoryError e) {
      why = e.toString(); // told to the caller: a reader that dies silently would look like a still screen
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

  /** Each frame's own: a caller may move its position. */
  private static ByteBuffer view(ByteBuffer buffer) {
    return buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN);
  }

  /** The file's frames. Its name goes at once: the memory lives as long as someone has it mapped, and nothing is left. */
  private static ByteBuffer[] map(Path file, int width, int height, int count) throws IOException {
    int size = Math.multiplyExact(Math.multiplyExact(width, height), 4);
    ByteBuffer[] buffers = new ByteBuffer[count];
    try (FileChannel c = FileChannel.open(file, Set.of(StandardOpenOption.READ, LinkOption.NOFOLLOW_LINKS))) {
      ByteBuffer all = c.map(FileChannel.MapMode.READ_ONLY, 0, (long) size * count);
      for (int i = 0; i < count; i++) buffers[i] = all.slice(i * size, size);
    } finally {
      Files.deleteIfExists(file);
    }
    return buffers;
  }
}
