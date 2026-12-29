package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.lang.ref.Cleaner;
import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;

/** A Java HardwareBuffer owns one reference, independent of other wrappers and of the reader. */
final class HardwareBuffers {
  static final String TYPE = "Landroid/hardware/HardwareBuffer;";
  private static final Cleaner CLEANER = Cleaner.create(r -> {
    Thread t = new Thread(null, r, "apksim-art-hardware-buffers", 0, false);
    t.setDaemon(true);
    return t;
  });

  // A cleanup action must not keep an entire guest alive through its memory mappings.
  private record Release(WeakReference<ArmBitmaps> owner, long handle) implements Runnable {
    public void run() {
      ArmBitmaps buffers = owner.get();
      if (buffers != null) buffers.release(handle);
    }
  }

  private ArmBitmaps.Hardware buffer;
  private Cleaner.Cleanable cleanup;
  private long handle;

  private HardwareBuffers(ArmBitmaps.Hardware buffer) { this.buffer = buffer; }

  static Obj wrap(ArmBitmaps.Hardware buffer, ArmBitmaps owner) {
    Obj peer = new Obj(TYPE);
    HardwareBuffers view = new HardwareBuffers(buffer);
    peer.data = view;
    if (owner != null) view.handle(owner);
    return peer;
  }

  /** A reader need not start native code. Only a JNI conversion allocates a handle. */
  synchronized long handle(ArmBitmaps owner) {
    if (buffer == null) return 0;
    if (handle == 0) {
      handle = owner.acquire(buffer);
      cleanup = CLEANER.register(this, new Release(new WeakReference<>(owner), handle));
    }
    return handle;
  }

  static Obj image(Vm vm, Object[] args) {
    Obj image = (Obj) args[0];
    var h = (ArmBitmaps.Hardware) Beans.value(image, "hardware", TYPE);
    if (h == null) {
      h = new ArmBitmaps.Hardware();
      h.width = h.stride = (int) args[2];
      h.height = (int) args[3];
      h.format = (int) args[4];
      h.usage = (long) args[5];
      h.pixels = ((ByteBuffer) vm.bridge.toHost(args[1], ByteBuffer.class)).duplicate().clear();
      h.bytes = h.pixels.remaining();
      Beans.set(image, "hardware", h);
    }
    return wrap(h, null);
  }

  private static ArmBitmaps.Hardware allocate(int width, int height, int format, long usage) {
    var h = new ArmBitmaps.Hardware();
    h.width = h.stride = width;
    h.height = height;
    h.format = format;
    h.usage = usage;
    h.bytes = Math.multiplyExact(Math.multiplyExact(width, height), ArmBitmaps.pixel(format));
    h.pixels = ByteBuffer.allocate(h.bytes);
    return h;
  }

  static Obj fromBitmap(Bitmaps.Pixels p) {
    if (!p.config.equals("HARDWARE")) throw new Vm.Thrown(new IllegalStateException("Bitmap is not hardware-backed"));
    synchronized (p) {
      if (p.hardware == null) {
        p.hardware = allocate(p.getWidth(), p.getHeight(), 1, 0x100);
        for (int c : Bitmaps.pixels(p))
          p.hardware.pixels.put((byte) (c >> 16)).put((byte) (c >> 8)).put((byte) c).put((byte) (c >>> 24));
        p.hardware.pixels.rewind();
      }
      return wrap(p.hardware, null);
    }
  }

  static Obj bitmap(Vm vm, Obj peer, Object space) {
    if (peer == null) throw new Vm.Thrown(new NullPointerException("buffer"));
    HardwareBuffers view = (HardwareBuffers) peer.data;
    Textures.Frame frame;
    synchronized (view) {
      ArmBitmaps.Hardware h = view.buffer;
      if (h == null) throw new Vm.Thrown(new IllegalStateException("HardwareBuffer is closed"));
      if ((h.usage & 0x100) == 0 || (h.usage & 0x4000) != 0)
        throw Gfx.illegal("Bitmap needs an unprotected GPU sampled image");
      if (h.pixels != null) frame = ArmBitmaps.frame(h, null);
      else {
        ArmRuntime rt = vm.natives.started();
        rt.mem.idle.enter();
        try { frame = rt.libc.bitmaps.frame(view.handle); }
        finally { rt.mem.idle.leave(); }
      }
    }
    if (frame == null) return null;
    // Like the default engine, keep an immutable copy even after the producer closes.
    var p = new Bitmaps.Pixels(frame.width(), frame.height());
    System.arraycopy(frame.pixels(), 0, Bitmaps.pixels(p), 0, frame.pixels().length);
    p.config = "HARDWARE";
    p.mutable = false;
    p.space = space;
    return Bitmaps.peer(vm, p);
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] args) {
    if (method.equals("create(IIIIJ)" + TYPE) || method.equals("isSupported(IIIIJ)Z")) {
      int width = (int) args[0], height = (int) args[1], format = (int) args[2], layers = (int) args[3];
      long usage = (long) args[4];
      if (width < 1 || height < 1 || layers < 1) throw Gfx.illegal("Invalid HardwareBuffer dimensions");
      boolean supported = format >= 1 && format <= 4 && layers == 1 && width <= 4096 && height <= 4096 && (usage & 0x4000) == 0;
      if (method.startsWith("isSupported")) return supported ? 1 : 0;
      if (!supported) throw Gfx.illegal("Unsupported HardwareBuffer configuration");
      return wrap(allocate(width, height, format, usage), null);
    }
    if (self == null || !(self.data instanceof HardwareBuffers view)) return Platform.MISSING;
    return view.call(method);
  }

  private synchronized Object call(String method) {
    if (method.equals("isClosed()Z")) return buffer == null ? 1 : 0;
    if (method.equals("close()V")) {
      buffer = null;
      if (cleanup != null) cleanup.clean();
      return null;
    }
    if (buffer == null) throw new Vm.Thrown(new IllegalStateException("HardwareBuffer is closed"));
    return switch (method) {
      case "getWidth()I" -> buffer.width;
      case "getHeight()I" -> buffer.height;
      case "getLayers()I" -> buffer.layers;
      case "getFormat()I" -> buffer.format;
      case "getUsage()J" -> buffer.usage;
      case "getId()J" -> buffer.id;
      default -> Platform.MISSING;
    };
  }
}
