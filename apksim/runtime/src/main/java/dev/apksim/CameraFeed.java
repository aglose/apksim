package dev.apksim;

import java.io.IOException;
import java.io.PrintWriter;
import java.util.Base64;
import java.util.function.Consumer;
import java.util.function.Function;
import java.util.function.Supplier;

/**
 * `camerawatch`: a control connection of a program that has pictures of its own for the app's cameras, such as a webcam's
 * (scripts/webcam.py), a page's or a test's. It is told which cameras the app has open, {@code camera open back},
 * {@code camera open front}, {@code camera open back front} or {@code camera idle} (the state now first), and sends what they see:
 * {@code frame BASE64}, a JPEG or PNG that is upright. Each stays in front of the cameras, instead of `--camera`'s own source, until the next one,
 * {@code end} or the connection's own end. This process opens no camera. Both engines use it (their Cameras and Camera
 * classes), each with its own kind of picture [P]; it needs only the JDK.
 *
 * <p>A picture that comes while the last one is still being decoded takes the place of any that waits, so a program that
 * sends faster than this process can decode is seen late by one picture, not by more and more.
 */
public final class CameraFeed<P> {
  /** The connection's lines, null at its end. */
  public interface Lines {
    String next() throws IOException;
  }

  /** A picture's bytes as the engine draws it. Null or an IOException: it is none. */
  public interface Decoder<P> {
    P decode(byte[] bytes) throws IOException;
  }

  /** More than a 4K webcam has, and less than would fill this process's memory. */
  private static final int MAX_PIXELS = 4096 * 4096, MAX_BYTES = 16 << 20;
  /** The longest line there is a use for. */
  public static final int LINE_MAX = MAX_BYTES / 3 * 4 + 64;
  public static final String IDLE = "idle";

  /** One connection. Guarded by the feed. */
  private static final class Program {
    byte[] next;  // waits to be decoded
    long ends;    // how often it said `end`: what was being decoded then is not shown
    boolean over;
  }

  private final Supplier<String> state;
  private final Decoder<P> decoder;
  private final Consumer<P> free;

  // All guarded by this:
  private Program feeding;  // the one whose picture is seen
  private P picture;        // its last one
  private long changes;

  /**
   * [state]: {@link #IDLE}, or the open cameras, {@code open back} and so on; asked again after each {@link #changed}. Null while
   * the app is not up yet: the program is told nothing and its last picture waits, as the [decoder] may need the app's process.
   * [free]: for a picture that will not be drawn again.
   */
  public CameraFeed(Supplier<String> state, Decoder<P> decoder, Consumer<P> free) {
    this.state = state;
    this.decoder = decoder;
    this.free = free;
  }

  /** The [state]'s words for what is open. */
  public static String open(boolean back, boolean front) {
    return !back && !front ? IDLE : "open" + (back ? " back" : "") + (front ? " front" : "");
  }

  /** For a [Decoder], before it makes the pixels. */
  public static void checkSize(int width, int height) throws IOException {
    if (width <= 0 || height <= 0) throw new IOException("not a JPEG or PNG picture");
    if ((long) width * height > MAX_PIXELS) throw new IOException("a picture of at most " + MAX_PIXELS + " pixels, not " + width + "x" + height);
  }

  /** The app opened or closed a camera, or the [state] is another for some other reason. */
  public synchronized void changed() {
    changes++;
    notifyAll();
  }

  /** What [look] makes of the program's picture, which it may not keep; null when no program has one. */
  public synchronized <R> R see(Function<? super P, R> look) {
    return picture == null ? null : look.apply(picture);
  }

  /** Serves a connection that asked for `camerawatch`, until it ends. */
  public void serve(Lines in, PrintWriter out) {
    Program me = new Program();
    out.println("ok camerawatch");
    // On a thread of its own, so that neither the app nor the lines to come wait for a picture to be decoded.
    Thread worker = new Thread(() -> work(me, out), "apksim-camerawatch");
    worker.setDaemon(true);
    worker.start();
    try {
      for (String line; (line = in.next()) != null; ) {
        String wrong = take(me, line.trim());
        if (wrong != null) out.println("error: camerawatch: " + wrong);
      }
    } catch (IOException e) {
      // the program went away
    } finally {
      synchronized (this) {
        end(me);
        me.over = true;
        notifyAll();
      }
    }
  }

  /** Null, or what is wrong with the line. */
  private String take(Program from, String line) {
    if (line.isEmpty()) return null;
    if (line.equals("end")) {
      end(from);
      return null;
    }
    if (!line.startsWith("frame ")) return "it takes `frame BASE64` and `end`";
    if (line.length() > LINE_MAX) return "a picture of at most " + MAX_BYTES + " bytes";
    byte[] bytes;
    try {
      bytes = Base64.getDecoder().decode(line.substring(6).trim());
    } catch (IllegalArgumentException e) {
      return "not Base64: " + e.getMessage();
    }
    synchronized (this) {
      from.next = bytes;
      notifyAll();
    }
    return null;
  }

  private synchronized void end(Program from) {
    from.next = null;
    from.ends++;
    if (feeding == from) show(null, null);
  }

  private void show(Program from, P next) {
    if (picture != null) free.accept(picture);
    picture = next;
    feeding = from;
  }

  /** Tells the program of the cameras, and decodes what it sent. */
  private void work(Program me, PrintWriter out) {
    String told = null;
    try {
      while (true) {
        long seen;
        synchronized (this) {
          seen = changes;
        }
        String now = state.get();  // not under the lock: it takes the engine's own
        if (now != null && !now.equals(told)) out.println("camera " + (told = now));
        byte[] bytes;
        long ends;
        synchronized (this) {
          while (!me.over && (now == null || me.next == null) && changes == seen) wait();
          if (me.over) return;
          if (now == null) continue;
          bytes = me.next;
          me.next = null;
          ends = me.ends;
        }
        if (bytes == null) continue;
        P next = null;
        String wrong = "not a JPEG or PNG picture";
        try {
          next = decoder.decode(bytes);
        } catch (IOException | RuntimeException e) {
          if (e.getMessage() != null) wrong = e.getMessage();
        }
        if (next == null) {
          out.println("error: camerawatch: " + wrong);
          continue;
        }
        synchronized (this) {
          if (me.ends == ends) show(me, next);
          else free.accept(next);
        }
      }
    } catch (InterruptedException e) {
      // Nobody interrupts it; ending is right if someone does.
    }
  }
}
