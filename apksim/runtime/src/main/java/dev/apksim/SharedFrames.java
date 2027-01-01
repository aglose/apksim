package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.PosixFilePermissions;
import java.time.Instant;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * The screen as raw pixels in a file both sides map, for a process on the same computer that shows it: `framewatch FILE`
 * turns a control connection into the feed (docs/shared-frames.md). {@link SharedSurface}'s protocol with a file in place
 * of its IOSurfaces, so that a host needs no native code and Linux has it too.
 *
 * <p>For each display size the instance makes a file of {@link #BUFFERS} frames, FILE.GEN, and writes `s GEN W H N PATH`.
 * Each frame presented is copied (one memcpy) into a free buffer of it, and the connection gets `f SEQ INDEX PRESENT_US
 * COPY_US DROPPED`. The host writes `r SEQ` when it is done with a frame; until then that buffer is not written again.
 * With no buffer free the frame is dropped, and the screen is drawn again at the next release, so a slow host gets fewer
 * frames, never a torn one, and always the last. The files are the host's to delete, once it has mapped them.
 *
 * <p>The raster thread copies, and queues the lines for a writer thread of the watch's own; a host that stops reading
 * until that queue is full ends its watch. Any number of watches, each with its own files. Nothing is copied or kept unless a
 * host asks.
 */
final class SharedFrames {
  /** One the host shows, one it was told of meanwhile, one on its way, and one to write into. */
  private static final int BUFFERS = 4;
  /** Lines a watch may have waiting for its writer: about a quarter second of frames. */
  private static final int QUEUE = 32;
  private static final CopyOnWriteArrayList<Watch> WATCHES = new CopyOnWriteArrayList<>();

  private SharedFrames() {}

  private static final class Watch {
    final Path file;
    final Socket socket;
    final ArrayBlockingQueue<String> queue = new ArrayBlockingQueue<>(QUEUE);
    // Guarded by this:
    boolean ended;
    int gen;
    int w;
    int h;
    Arena arena;  // of the file mapped now
    MemorySegment pixels;
    final long[] holds = new long[BUFFERS];  // by buffer: the frame in it that the host has not released, or 0
    long seq;
    long dropped;
    boolean owed;  // a frame was dropped, and none was sent since

    Watch(Path file, Socket socket) {
      this.file = file;
      this.socket = socket;
    }

    synchronized void frame(ByteBuffer from, int width, int height) {
      if (ended) return;
      Instant i = Instant.now();  // the present time, on the clock FrameStream's header uses
      long presentUs = i.getEpochSecond() * 1_000_000L + i.getNano() / 1000;
      if (width != w || height != h) {
        try {
          allocate(width, height);
        } catch (IOException | InternalError e) {
          fail("the frames' file: " + e);
        }
        if (ended) return;
      }
      int free = 0;
      while (free < BUFFERS && holds[free] != 0) free++;
      if (free == BUFFERS) {
        dropped++;
        owed = true;
        return;
      }
      long t0 = System.nanoTime();
      long size = 4L * w * h;
      MemorySegment.copy(MemorySegment.ofBuffer(from), 0, pixels, free * size, size);
      long copyUs = (System.nanoTime() - t0) / 1000;
      holds[free] = ++seq;
      owed = false;
      say("f " + seq + ' ' + free + ' ' + presentUs + ' ' + copyUs + ' ' + dropped);
    }

    /** A file for frames of this size. The one before is let go; the host keeps its own mapping of it. */
    private void allocate(int width, int height) throws IOException {
      release();
      long size = 4L * width * height * BUFFERS;
      Path next = Path.of(file + "." + (gen + 1));
      // Made here, never followed or taken over, and the user's alone: it holds the screen.
      try (FileChannel c = FileChannel.open(next, java.util.Set.of(StandardOpenOption.CREATE_NEW, StandardOpenOption.READ,
          StandardOpenOption.WRITE), PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rw-------")))) {
        gen++;  // only now: end() deletes the files up to this one, and one that was there already is not ours
        fill(c, size);
        arena = Arena.ofShared();
        pixels = c.map(FileChannel.MapMode.READ_WRITE, 0, size, arena);
      }
      w = width;
      h = height;
      java.util.Arrays.fill(holds, 0);
      say("s " + gen + ' ' + w + ' ' + h + ' ' + BUFFERS + ' ' + next);
    }

    private void release() {
      if (arena != null) arena.close();
      arena = null;
      pixels = null;
      w = h = 0;
    }

    synchronized void released(long frame) {
      for (int i = 0; i < BUFFERS; i++) if (holds[i] == frame) holds[i] = 0;
      if (!owed) return;
      owed = false;  // asked for once: a drop of that frame owes another
      Control.submit(new Control.Pending(new String[] {"redraw"}));
    }

    private void say(String line) {
      if (!queue.offer(line)) end();
    }

    private void fail(String why) {
      System.err.println("[apksim] framewatch: " + why + ", ending the watch");
      end();
    }

    /** No more frames. The connection closes, which ends the host's feed and this watch's threads. */
    synchronized void end() {
      if (ended) return;
      ended = true;
      WATCHES.remove(this);
      release();
      try {
        for (int g = 1; g <= gen; g++) Files.deleteIfExists(Path.of(file + "." + g));  // any the host never came to
        socket.close();
      } catch (IOException e) {
        // closed already
      }
    }
  }

  /** `framewatch FILE`: runs on the control connection's thread until it closes. */
  static void serve(Path file, Socket socket, BufferedReader in, PrintWriter out) {
    Watch watch = new Watch(file, socket);
    out.println("ok framewatch");
    WATCHES.add(watch);
    Thread writer = new Thread(() -> {
      ThreadQos.ui();
      try {
        do {
          out.println(watch.queue.take());
        } while (!out.checkError());
      } catch (InterruptedException e) {
        // the watch ended
      }
      watch.end();
    }, "apksim-framewatch");
    writer.setDaemon(true);
    writer.start();
    try {
      Control.submit(new Control.Pending(new String[] {"redraw"}));  // the current screen, even if nothing changes
      for (String line; (line = in.readLine()) != null; ) {
        String[] w = line.trim().split("\\s+");
        for (int i = 1; w[0].equals("r") && i < w.length; i++) watch.released(Long.parseLong(w[i]));
      }
    } catch (IOException | NumberFormatException e) {
      // the watch ended and closed the connection, or the host went away or lost its place
    } finally {
      watch.end();
      writer.interrupt();
    }
  }

  static boolean active() {
    return !WATCHES.isEmpty();
  }

  /** Whether the home or lock screen stands for the app, whose own frames are then not sent (as in FrameStream). */
  private static boolean hidden;

  static synchronized void hidden(boolean now) {
    hidden = now;
  }

  /** The app's screen just presented, from the raster thread. BGRA. */
  static void frame(ByteBuffer pixels, int w, int h) {
    publish(pixels, w, h, false);
  }

  /** What stands for a hidden app's, from the main thread. */
  static void placeholder(ByteBuffer pixels, int w, int h) {
    publish(pixels, w, h, true);
  }

  private static synchronized void publish(ByteBuffer pixels, int w, int h, boolean placeholder) {
    if (hidden != placeholder || pixels.remaining() != w * h * 4) return;
    for (Watch watch : WATCHES) watch.frame(pixels, w, h);
  }

  /** Written, not only sized: a full disk is an error here, but a fault in the copy to a hole's page once C is mapped. */
  static void fill(FileChannel c, long size) throws IOException {
    ByteBuffer zeros = ByteBuffer.allocateDirect(1 << 20);
    for (long at = 0; at < size; at += zeros.limit()) {
      zeros.clear().limit((int) Math.min(zeros.capacity(), size - at));
      for (long to = at; zeros.hasRemaining(); ) to += c.write(zeros, to);
    }
  }
}
