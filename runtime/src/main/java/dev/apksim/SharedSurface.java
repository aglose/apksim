package dev.apksim;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.PrintWriter;
import java.nio.ByteBuffer;
import java.time.Instant;
import java.util.concurrent.ArrayBlockingQueue;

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
 * that surface is not drawn into again. With no surface free the frame is dropped, counted in DROPPED, and drawn again
 * once one is released, so a host that holds frames gets fewer of them, never a torn one, and always the last.
 *
 * <p>The raster thread never waits: it copies, and queues the lines and ring messages for a writer thread of the
 * watch's own. A host that stops reading until that queue is full, or whose service will not take a ring message, ends
 * the watch. One watcher at a time; it ends when its connection closes. Spike S1 (PR 585) measured the path: 0.2 ms
 * from present to the host against 7 ms over H.264.
 */
final class SharedSurface {
  /** Lines and rings a watch may have waiting for its writer: about a quarter second of frames. */
  private static final int QUEUE = 32;
  private static final Object LOCK = new Object();
  private static volatile Watch current;
  private static int ids;          // guarded by LOCK
  private static boolean loaded;   // guarded by LOCK

  private SharedSurface() {}

  private static final class Watch {
    final int id;
    final int hostPort;  // a send right to the host's service, the writer's to free
    final PrintWriter out;
    final ArrayBlockingQueue<Object> queue = new ArrayBlockingQueue<>(QUEUE);
    volatile boolean ended;
    volatile boolean redrawWanted;  // a frame was dropped: draw again when the host releases one
    // The raster thread's own:
    long seq;
    int gen;
    long dropped;

    Watch(int id, int hostPort, PrintWriter out) {
      this.id = id;
      this.hostPort = hostPort;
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
      watch.redrawWanted = true;
      return;
    }
    if (r < 0) return;
    watch.seq = seq;
    if ((r & 0x100) != 0) {
      int[] ports = nativeRingPorts(watch.id);
      if (ports == null) return;  // the watch ended meanwhile
      if (!watch.queue.offer(new Ring(++watch.gen, w, h, ports))) {
        nativeDropPorts(ports);
        end(watch);
        return;
      }
    }
    String line = "f " + seq + ' ' + (r & 0xff) + ' ' + presentUs + ' ' + copyUs + ' ' + watch.dropped;
    if (!watch.queue.offer(line)) end(watch);
  }

  /** Ends a watch: no more frames, and the ring is let go (the host keeps the surfaces it holds). Any thread. */
  private static void end(Watch watch) {
    synchronized (LOCK) {
      if (watch.ended) return;
      watch.ended = true;
      if (current == watch) current = null;
      nativeStop(watch.id);
    }
  }

  /** The watch's writer: sends rings and lines in order until the watch ends, then frees what it still holds. */
  private static void write(Watch watch) {
    try {
      while (!watch.ended) {
        Object o = watch.queue.take();
        if (watch.ended) {
          if (o instanceof Ring ring) nativeDropPorts(ring.ports);
          break;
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
        }
        if (watch.out.checkError()) {
          end(watch);
          break;
        }
      }
    } catch (InterruptedException e) {
      // the connection closed
    } finally {
      for (Object o; (o = watch.queue.poll()) != null; ) if (o instanceof Ring ring) nativeDropPorts(ring.ports);
      nativeDeallocate(watch.hostPort);
    }
  }

  /** `surfacewatch NAME`: runs on the control connection's thread until it closes. */
  static void serve(String[] args, BufferedReader in, PrintWriter out) throws IOException {
    if (!HostOs.MAC) {
      out.println("error: surfacewatch is Mac only (use `stream` for frames over the connection)");
      return;
    }
    if (args.length != 2) {
      out.println("error: usage: surfacewatch NAME (a Mach service the host checked in)");
      return;
    }
    Watch watch;
    synchronized (LOCK) {
      if (current != null) {
        out.println("error: another surfacewatch is attached");
        return;
      }
      if (!loaded) {
        try {
          System.load(HostOs.runtimeLib("libsharedsurface").toString());
        } catch (UnsatisfiedLinkError e) {
          out.println("error: surfacewatch: libsharedsurface is not built (scripts/build-native.sh)");
          return;
        }
        loaded = true;
      }
      int port = nativeLookup(args[1]);
      if (port <= 0) {
        out.println("error: surfacewatch: no Mach service " + args[1] + " (bootstrap_look_up " + -port + ")");
        return;
      }
      watch = new Watch(++ids, port, out);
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
        if (watch.redrawWanted) {
          watch.redrawWanted = false;
          Control.submit(new Control.Pending(new String[] {"redraw"}));
        }
      }
    } finally {
      end(watch);
      writer.interrupt();
    }
  }
}
