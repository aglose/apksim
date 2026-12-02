package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.time.Instant;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;

/**
 * The screen as shared IOSurfaces, for a process on the same Mac that shows it (a system shell compositing several
 * instances, a host app): `surfacewatch NAME` turns a control connection into the feed (docs/shared-surfaces.md).
 * Mac only; nothing runs unless a host asks.
 *
 * <p>The host checks in a Mach service NAME first ({@code bootstrap_check_in}). The instance looks it up and, when it
 * makes a ring of surfaces (the first frame, a new screen size), sends their Mach send rights to it in one message
 * ({@code native/sharedsurface.m}), then writes `s GEN W H N` on the connection. Each frame presented is copied (one
 * memcpy, 0.16 ms at phone size) into a free surface of the ring, and the connection gets `f SEQ INDEX PRESENT_US
 * COPY_US DROPPED`. The host writes `r SEQ` when it is done with a frame (another replaced it on screen); until then
 * that surface is not drawn into again. With no surface free the frame is dropped, counted in DROPPED, and the writer
 * asks for it to be drawn again, after {@link #REDRAW_MS} ms and then backing off to {@link #REDRAW_MAX_MS} ms, until
 * one is free, so a host that holds frames gets fewer of them, never a torn one, and always the last, and a host that
 * holds every surface for long does not cost a full frame every 8 ms.
 *
 * <p>The raster thread never waits: it copies, and queues the lines and ring messages for a writer thread of the
 * watch's own. A host that stops reading until that queue is full, or whose service will not take a ring message, ends
 * the watch, and an ended watch closes its connection, so the host sees the feed end rather than a still screen. One
 * watcher at a time; it ends when its connection closes. Spike S1 (PR 585) measured the path: 0.2 ms
 * from present to the host against 7 ms over H.264.
 */
final class SharedSurface {
  /** Lines and rings a watch may have waiting for its writer: about a quarter second of frames. */
  private static final int QUEUE = 32;
  /** After a dropped frame, how often the writer asks for the screen again until a surface is free. */
  private static final long REDRAW_MS = 8;
  /** The longest wait between those redraws, reached by doubling while no surface comes free. */
  private static final long REDRAW_MAX_MS = 250;
  /** Queued by the raster thread at a drop: wakes the writer to start asking for redraws. */
  private static final Object DROP = new Object();
  private static final Object LOCK = new Object();
  private static volatile Watch current;
  private static int ids;          // guarded by LOCK
  private static boolean loaded;   // guarded by LOCK

  private SharedSurface() {}

  private static final class Watch {
    final int id;
    final int hostPort;  // a send right to the host's service, the writer's to free
    final Socket socket;
    final PrintWriter out;
    final ArrayBlockingQueue<Object> queue = new ArrayBlockingQueue<>(QUEUE);
    volatile boolean ended;
    volatile boolean dropSignalled;  // a DROP is queued or the writer is asking for redraws
    // The raster thread's own:
    long seq;
    int gen;
    long dropped;

    Watch(int id, int hostPort, Socket socket, PrintWriter out) {
      this.id = id;
      this.hostPort = hostPort;
      this.socket = socket;
      this.out = out;
    }
  }

  private record Ring(int gen, int w, int h, int[] ports) {}

  static boolean active() {
    return current != null;
  }

  private static native int nativeLookup(String name);

  private static native void nativeDeallocate(int port);

  private static native void nativeStart(int watch);

  private static native void nativeStop(int watch);

  private static native void nativeRelease(int watch, long seq);

  /** Whether a frame was dropped since the last call (the flag is kept with the ring, under its lock), clearing it. */
  private static native boolean nativeTakeDropped(int watch);

  private static native int nativeFrame(int watch, ByteBuffer pixels, int w, int h, long seq);

  private static native int[] nativeRingPorts(int watch);

  private static native int nativeSendRing(int hostPort, int[] ports, int gen, int w, int h);

  private static native void nativeDropPorts(int[] ports);

  /** From the raster thread, after {@link SimWindow#present}. */
  static void frame(ByteBuffer pixels, int w, int h) {
    Watch watch = current;
    if (watch == null || watch.ended) return;
    Instant i = Instant.now();  // the present time, on the clock FrameStream's header uses
    long presentUs = i.getEpochSecond() * 1_000_000L + i.getNano() / 1000;
    long t0 = System.nanoTime();
    long seq = watch.seq + 1;
    int r = nativeFrame(watch.id, pixels, w, h, seq);
    int copyUs = (int) ((System.nanoTime() - t0) / 1000);
    if (r == -2) {
      watch.dropped++;
      if (!watch.dropSignalled) {
        watch.dropSignalled = true;
        // A full queue usually ends the watch at the next frame line; if the writer drains a slot first, the next drop
        // must queue a DROP again.
        if (!watch.queue.offer(DROP)) watch.dropSignalled = false;
      }
      return;
    }
    if (r < 0) return;
    watch.seq = seq;
    if ((r & 0x100) != 0) {
      int[] ports = nativeRingPorts(watch.id);
      if (ports == null) {  // the watch ended meanwhile, or a surface had no Mach port
        end(watch);
        return;
      }
      if (!watch.queue.offer(new Ring(++watch.gen, w, h, ports))) {
        nativeDropPorts(ports);
        end(watch);
        return;
      }
      if (watch.ended) drain(watch);  // the writer may have drained and gone before the offer
    }
    String line = "f " + seq + ' ' + (r & 0xff) + ' ' + presentUs + ' ' + copyUs + ' ' + watch.dropped;
    if (!watch.queue.offer(line)) end(watch);
  }

  /**
   * Ends a watch: no more frames, the ring is let go (the host keeps the surfaces it holds) and the connection closes,
   * which ends the host's feed and unblocks the watch's threads. Any thread: closing a socket does not wait.
   */
  private static void end(Watch watch) {
    synchronized (LOCK) {
      if (watch.ended) return;
      watch.ended = true;
      if (current == watch) current = null;
      nativeStop(watch.id);
    }
    try {
      watch.socket.close();
    } catch (IOException e) {
      // closed already
    }
  }

  /** Frees the rights of rings no one will send. */
  private static void drain(Watch watch) {
    for (Object o; (o = watch.queue.poll()) != null; ) if (o instanceof Ring ring) nativeDropPorts(ring.ports);
  }

  /** The watch's writer: sends rings and lines in order until the watch ends, then frees what it still holds. */
  private static void write(Watch watch) {
    try {
      boolean redrawing = false;  // asking for the screen again after a drop, every `wait` ms
      long wait = REDRAW_MS;
      while (!watch.ended) {
        Object o = redrawing ? watch.queue.poll(wait, TimeUnit.MILLISECONDS) : watch.queue.take();
        if (watch.ended) {
          if (o instanceof Ring ring) nativeDropPorts(ring.ports);
          break;
        }
        if (o == DROP) {
          if (!redrawing) wait = REDRAW_MS;
          redrawing = true;
          continue;
        }
        if (o == null) {
          // No frame for `wait` ms since a drop. Clear the signal before taking the flag, so a drop after this
          // queues a new DROP and one before it is in the flag.
          watch.dropSignalled = false;
          if (nativeTakeDropped(watch.id)) {
            watch.dropSignalled = true;
            Control.submit(new Control.Pending(new String[] {"redraw"}));
            wait = Math.min(wait * 2, REDRAW_MAX_MS);
          } else {
            redrawing = false;
          }
          continue;
        }
        if (o instanceof Ring ring) {
          int rc = nativeSendRing(watch.hostPort, ring.ports, ring.gen, ring.w, ring.h);
          if (rc != 0) {
            System.err.println("[apksim] surfacewatch: the host's service did not take the surfaces (mach_msg " + rc + "), ending the watch");
            end(watch);
            break;
          }
          watch.out.println("s " + ring.gen + ' ' + ring.w + ' ' + ring.h + ' ' + ring.ports.length);
        } else {
          watch.out.println((String) o);
          wait = REDRAW_MS;  // a frame went out, so surfaces come free again: ask quickly at the next drop
        }
        if (watch.out.checkError()) {
          end(watch);
          break;
        }
      }
    } catch (InterruptedException e) {
      // the connection closed
    } finally {
      drain(watch);
      nativeDeallocate(watch.hostPort);
    }
  }

  /**
   * `surfacewatch NAME`: runs on the control connection's thread until it closes. Returns false at once, having
   * answered with the error, when there is no watch, so the connection stays a control connection.
   */
  static boolean serve(String[] args, Socket socket, BufferedReader in, PrintWriter out) throws IOException {
    if (!HostOs.MAC) {
      out.println("error: surfacewatch is Mac only (use `stream` for frames over the connection)");
      return false;
    }
    if (args.length != 2) {
      out.println("error: usage: surfacewatch NAME (a Mach service the host checked in)");
      return false;
    }
    Watch watch;
    synchronized (LOCK) {
      if (current != null) {
        out.println("error: another surfacewatch is attached");
        return false;
      }
      if (!loaded) {
        try {
          System.load(HostOs.runtimeLib("libsharedsurface").toString());
        } catch (UnsatisfiedLinkError e) {
          out.println("error: surfacewatch: libsharedsurface is not built (scripts/build-native.sh)");
          return false;
        }
        loaded = true;
      }
      int port = nativeLookup(args[1]);
      if (port <= 0) {
        out.println("error: surfacewatch: no Mach service " + args[1] + " (bootstrap_look_up " + -port + ")");
        return false;
      }
      watch = new Watch(++ids, port, socket, out);
      nativeStart(watch.id);
      out.println("ok surfacewatch");
      current = watch;
    }
    Thread writer = new Thread(() -> write(watch), "apksim-surfacewatch");
    writer.setDaemon(true);
    writer.start();
    Control.submit(new Control.Pending(new String[] {"redraw"}));  // the current screen, even if nothing changes
    try {
      for (String line; (line = in.readLine()) != null && !watch.ended; ) {
        String[] w = line.trim().split("\\s+");
        if (!w[0].equals("r")) continue;
        for (int k = 1; k < w.length; k++) {
          try {
            nativeRelease(watch.id, Long.parseLong(w[k]));
          } catch (NumberFormatException e) {
            // not a frame number: ignored, as unknown lines are
          }
        }
      }
    } catch (IOException e) {
      // the watch ended and closed the connection, or the host went away
    } finally {
      end(watch);
      writer.interrupt();
    }
    return true;
  }
}
