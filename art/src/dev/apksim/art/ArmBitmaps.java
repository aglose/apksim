package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.util.HashMap;
import java.util.Map;

/** libjnigraphics, and the AHardwareBuffers of libandroid that the processor reads and writes.
 * A Bitmap keeps its pixels in Java, so a lock copies them to guest memory and its unlock copies them back. */
final class ArmBitmaps {
  private static final int RGBA = 1, RGB_565 = 4, RGBA_4444 = 7, ALPHA = 8;
  private final ArmMemory mem;
  private static final class Lock { long address; int count; }
  private final Map<BufferedImage, Lock> locks = new java.util.IdentityHashMap<>();
  static final class Hardware {
    final long id = NEXT_ID.incrementAndGet();
    int width, height, layers = 1, format, stride, refs;
    long usage, bits, handle;
    int bytes;
    java.nio.ByteBuffer pixels; // A reader's buffer, kept independently of Image.close().
  }
  private static final java.util.concurrent.atomic.AtomicLong NEXT_ID = new java.util.concurrent.atomic.AtomicLong();
  private final Map<Long, Hardware> buffers = new HashMap<>();

  ArmBitmaps(ArmMemory mem) { this.mem = mem; }

  ArmImport bind(String name) {
    return switch (name) {
      case "AndroidBitmap_getInfo", "AndroidBitmap_lockPixels", "AndroidBitmap_unlockPixels", "AndroidBitmap_getDataSpace" ->
          (cpu, s) -> { synchronized (this) { return bitmap(name, cpu, s); } };
      case "AHardwareBuffer_fromHardwareBuffer" -> (cpu, s) -> {
        if (cpu.x[0] != s.env || !(s.refs.ref(cpu.x[1]) instanceof Obj o) || !(o.data instanceof HardwareBuffers view)) return 0;
        return view.handle(this);
      };
      case "AHardwareBuffer_toHardwareBuffer" -> (cpu, s) -> {
        if (cpu.x[0] != s.env) return 0;
        synchronized (this) {
          Hardware h = buffers.get(cpu.x[1]);
          return h == null ? 0 : s.refs.local(HardwareBuffers.wrap(h, this));
        }
      };
      case "AHardwareBuffer_allocate", "AHardwareBuffer_acquire", "AHardwareBuffer_release", "AHardwareBuffer_describe",
          "AHardwareBuffer_lock", "AHardwareBuffer_unlock", "AHardwareBuffer_isSupported", "AHardwareBuffer_getId" ->
          (cpu, s) -> { synchronized (this) { return hardware(name, cpu); } };
      default -> null;
    };
  }

  private static int format(BufferedImage image) {
    return !(image instanceof Bitmaps.Pixels p) ? RGBA : switch (p.config) {
      case "RGB_565" -> RGB_565;
      case "ARGB_4444" -> RGBA_4444;
      case "ALPHA_8" -> ALPHA;
      case "ARGB_8888", "HARDWARE" -> RGBA;
      default -> throw new UnsupportedOperationException("ARM64 pixels of a " + p.config + " bitmap");
    };
  }
  private static int bytes(int format) { return format == RGBA ? 4 : format == ALPHA ? 1 : 2; }

  private long bitmap(String name, ArmCpu cpu, ArmRuntime.State state) {
    long out = cpu.x[2];
    if (cpu.x[0] == 0 || cpu.x[1] == 0) return -1;
    if (!(state.refs.ref(cpu.x[1]) instanceof Obj o) || !o.type.equals(Bitmaps.TYPE)) return -1;
    if (!(o.data instanceof BufferedImage image)) return -1; // recycled
    int width = image.getWidth(), height = image.getHeight(), format = format(image), stride = width * bytes(format);
    Bitmaps.Pixels p = image instanceof Bitmaps.Pixels q ? q : null;
    boolean hardware = p != null && p.config.equals("HARDWARE");
    switch (name) {
      case "AndroidBitmap_getInfo" -> {
        if (out == 0) return 0;
        mem.write(out, 4, width);
        mem.write(out + 4, 4, height);
        mem.write(out + 8, 4, stride);
        mem.write(out + 12, 4, format);
        int alpha = p != null && (!p.alpha || format == RGB_565) ? 1 : p != null && !p.premultiplied ? 2 : 0;
        mem.write(out + 16, 4, alpha | (hardware ? 1 << 31 : 0));
      }
      case "AndroidBitmap_getDataSpace" -> { return 142671872; } // sRGB
      case "AndroidBitmap_lockPixels" -> {
        if (hardware) return -1;
        Lock lock = locks.get(image);
        if (lock == null) {
          lock = new Lock();
          lock.address = mem.allocate((long) stride * height);
          copy(image, lock.address, format, true);
          locks.put(image, lock);
        }
        lock.count++;
        if (out != 0) mem.write(out, 8, lock.address);
      }
      case "AndroidBitmap_unlockPixels" -> {
        Lock lock = locks.get(image);
        if (lock == null) return -1;
        copy(image, lock.address, format, false);
        if (p != null) p.generation++;
        if (--lock.count == 0) { locks.remove(image); mem.free(lock.address); }
      }
      default -> throw new AssertionError(name);
    }
    return 0;
  }

  private void copy(BufferedImage image, long address, int format, boolean out) {
    int[] pixels = Bitmaps.pixels(image);
    int width = image.getWidth(), height = image.getHeight(), size = bytes(format);
    byte[] row = new byte[width * size];
    for (int y = 0; y < height; y++, address += row.length) {
      int at = y * width;
      if (out) {
        for (int x = 0, b = 0; x < width; x++, b += size) {
          int c = pixels[at + x], r = c >>> 16 & 255, g = c >>> 8 & 255, l = c & 255, a = c >>> 24;
          if (format == RGBA) { row[b] = (byte) r; row[b + 1] = (byte) g; row[b + 2] = (byte) l; row[b + 3] = (byte) a; continue; }
          if (format == ALPHA) { row[b] = (byte) a; continue; }
          int v = format == RGB_565 ? r >> 3 << 11 | g >> 2 << 5 | l >> 3 : r >> 4 << 12 | g >> 4 << 8 | l >> 4 << 4 | a >> 4;
          row[b] = (byte) v;
          row[b + 1] = (byte) (v >> 8);
        }
        mem.put(address, row);
        continue;
      }
      mem.get(address, row, 0, row.length);
      for (int x = 0, b = 0; x < width; x++, b += size) {
        int c;
        if (format == RGBA) c = row[b + 3] << 24 | (row[b] & 255) << 16 | (row[b + 1] & 255) << 8 | row[b + 2] & 255;
        else if (format == ALPHA) c = row[b] << 24;
        else {
          int v = row[b] & 255 | (row[b + 1] & 255) << 8;
          if (format == RGB_565) {
            int r = v >> 11, g = v >> 5 & 63, l = v & 31;
            c = 0xff000000 | (r << 3 | r >> 2) << 16 | (g << 2 | g >> 4) << 8 | l << 3 | l >> 2;
          } else c = (v & 15) * 17 << 24 | (v >> 12) * 17 << 16 | (v >> 8 & 15) * 17 << 8 | (v >> 4 & 15) * 17;
        }
        pixels[at + x] = c;
      }
    }
  }

  static int pixel(int format) {
    return switch (format) {
      case 1, 2 -> 4;    // RGBA, RGBX
      case 3 -> 3;       // RGB
      case 4 -> 2;       // RGB_565
      case 0x16 -> 8;    // half floats
      case 0x2b -> 4;    // 10 bits a colour
      case 0x21, 0x38 -> 1; // BLOB, R8
      default -> 0;
    };
  }

  synchronized long acquire(Hardware h) {
    if (h.refs == 0) {
      h.handle = mem.allocate(16);
      buffers.put(h.handle, h);
    }
    h.refs++;
    return h.handle;
  }

  synchronized boolean retain(long handle) {
    Hardware h = buffers.get(handle);
    if (h == null) return false;
    h.refs++;
    return true;
  }

  synchronized void release(long handle) {
    Hardware h = buffers.get(handle);
    if (h == null || --h.refs != 0) return;
    buffers.remove(handle);
    if (h.bits != 0) mem.free(h.bits);
    mem.free(handle);
    h.bits = h.handle = 0;
  }

  /** Snapshot top-down rows at texture binding time. No YUV conversion is implemented. */
  synchronized Textures.Frame frame(long handle) {
    return frame(buffers.get(handle), mem);
  }

  static Textures.Frame frame(Hardware h, ArmMemory mem) {
    if (h == null || (h.usage & 0x4000) != 0 || h.format < 1 || h.format > 4 || h.width > 4096 || h.height > 4096) return null;
    int[] pixels = new int[h.width * h.height];
    int step = pixel(h.format);
    byte[] row = new byte[h.stride * step];
    for (int y = 0; y < h.height; y++) {
      if (h.pixels != null) h.pixels.get(y * row.length, row);
      else mem.get(h.bits + (long) y * row.length, row, 0, row.length);
      for (int x = 0, at = 0; x < h.width; x++, at += step) {
        int color;
        if (h.format == RGB_565) {
          int v = (row[at] & 255) | (row[at + 1] & 255) << 8;
          int r = v >> 11, g = v >> 5 & 63, b = v & 31;
          color = 0xff000000 | (r << 3 | r >> 2) << 16 | (g << 2 | g >> 4) << 8 | b << 3 | b >> 2;
        } else {
          int alpha = h.format == RGBA ? row[at + 3] << 24 : 0xff000000;
          color = alpha | (row[at] & 255) << 16 | (row[at + 1] & 255) << 8 | row[at + 2] & 255;
        }
        pixels[y * h.width + x] = color;
      }
    }
    return new Textures.Frame(h.width, h.height, pixels, 0);
  }

  private long hardware(String name, ArmCpu cpu) {
    long a = cpu.x[0], b = cpu.x[1];
    if (name.equals("AHardwareBuffer_allocate") || name.equals("AHardwareBuffer_isSupported")) {
      int width = (int) mem.read(a, 4), height = (int) mem.read(a + 4, 4), layers = (int) mem.read(a + 8, 4), format = (int) mem.read(a + 12, 4);
      int size = pixel(format);
      long count = (long) width * height;
      boolean yuv = format == 0x23 && ((width | height) & 1) == 0; // Y8Cb8Cr8_420
      long bytes = yuv ? count + count / 2 : count * size;
      boolean fits = width > 0 && height > 0 && layers == 1 && (yuv || size != 0) && (format != 0x21 || height == 1)
          && count <= ArmMemory.LIMIT && bytes <= ArmMemory.LIMIT - mem.used();
      if (name.endsWith("isSupported")) return fits ? 1 : 0;
      if (!fits) { mem.write(b, 8, 0); return -22; }
      Hardware h = new Hardware();
      h.width = width; h.height = height; h.layers = layers; h.format = format; h.stride = width;
      h.usage = mem.read(a + 16, 8);
      h.bytes = (int) bytes;
      h.bits = mem.allocateAligned(h.bytes, 64);
      mem.fill(h.bits, h.bytes, 0);
      mem.write(b, 8, acquire(h));
      return 0;
    }
    Hardware h = buffers.get(a);
    if (h == null) return -22;
    switch (name) {
      case "AHardwareBuffer_acquire" -> retain(a);
      case "AHardwareBuffer_release" -> release(a);
      case "AHardwareBuffer_describe" -> {
        int[] words = {h.width, h.height, h.layers, h.format};
        for (int i = 0; i < 4; i++) mem.write(b + 4 * i, 4, words[i]);
        mem.write(b + 16, 8, h.usage);
        mem.write(b + 24, 4, h.stride);
        mem.write(b + 28, 4, 0);
        mem.write(b + 32, 8, 0);
      }
      case "AHardwareBuffer_lock" -> {
        if ((b & 0xff) == 0 || h.format == 0x23 || cpu.x[4] == 0) return -22;
        if (h.pixels != null) {
          if ((b & 0xff & ~h.usage) != 0) return -22;
          if (h.bits == 0) {
            if (h.pixels.hasArray()) h.bits = mem.allocateShared(h.pixels.array());
            else h.bits = mem.allocateAligned(h.bytes, 64);
          }
          if (!h.pixels.hasArray()) {
            byte[] bytes = new byte[h.bytes];
            h.pixels.get(0, bytes);
            mem.put(h.bits, bytes);
          }
        }
        mem.write(cpu.x[4], 8, h.bits);
      }
      case "AHardwareBuffer_unlock" -> {
        if (h.pixels != null && !h.pixels.hasArray() && h.bits != 0 && (h.usage & 0xf0) != 0)
          h.pixels.put(0, mem.get(h.bits, h.bytes));
        if (b != 0) mem.write(b, 4, -1);
      }
      case "AHardwareBuffer_getId" -> mem.write(b, 8, h.id);
      default -> throw new AssertionError(name);
    }
    return 0;
  }
}
