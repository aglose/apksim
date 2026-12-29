package dev.apksim.art;

import java.util.HashMap;
import java.util.Map;

/** ANativeWindow software buffers. A raster worker locks tightly packed RGBA_8888 guest bytes.
 * Only the completed pixels cross to the SurfaceView, never guest pointers. */
final class ArmWindow {
  private final ArmMemory mem;
  private final Map<Long, Window> windows = new HashMap<>();

  private static final class Window {
    final GuestSurface surface;
    int references = 1;
    int requestedWidth, requestedHeight, format = 1;
    int width, height; // dimensions of the allocated buffer
    int width() { return requestedWidth == 0 ? surface.width() : requestedWidth; }
    int height() { return requestedHeight == 0 ? surface.height() : requestedHeight; }
    long bits;
    byte[] pixels;
    boolean locked;
    Window(GuestSurface surface) { this.surface = surface; }
  }

  ArmWindow(ArmMemory mem) { this.mem = mem; }

  synchronized GuestSurface surface(long handle) {
    Window window = windows.get(handle);
    return window == null ? null : window.surface;
  }

  private long lock(Window window, long buffer, long dirty) {
    if (window.locked) return -16;
    GuestSurface surface = window.surface;
    if (!surface.valid()) return -19;
    int width = window.width(), height = window.height();
    if (width <= 0 || height <= 0) return -12;
    if (window.pixels == null || window.width != width || window.height != height) {
      release(window);
      if ((long) width * height > (ArmMemory.LIMIT - mem.used()) / 4) return -12;
      window.pixels = new byte[width * height * 4];
      window.bits = mem.allocateAligned(window.pixels.length, ArmMemory.PAGE); // pages of its own, which translated code reaches fastest
      window.width = width;
      window.height = height;
    }
    mem.put(buffer, new byte[48]); // ANativeWindow_Buffer: four ints, the address and six reserved words
    mem.write(buffer, 4, width);
    mem.write(buffer + 4, 4, height);
    mem.write(buffer + 8, 4, width);
    mem.write(buffer + 12, 4, window.format);
    if (dirty != 0) {
      // The buffer keeps the last frame, but a producer that asks is told to repaint all of it.
      mem.write(dirty, 8, 0);
      mem.write(dirty + 8, 4, width);
      mem.write(dirty + 12, 4, height);
    }
    mem.write(buffer + 16, 8, window.bits);
    window.locked = true;
    return 0;
  }

  private void release(Window window) {
    if (window.pixels != null) mem.free(window.bits);
    window.pixels = null;
    window.locked = false;
  }

  private long post(Window window) {
    if (!window.locked) return -22;
    window.locked = false;
    if (!window.surface.valid()) return -19;
    mem.get(window.bits, window.pixels, 0, window.pixels.length);
    window.surface.post(window.pixels, window.width, window.height, window.requestedWidth != 0, window.format == 2);
    return 0;
  }

  synchronized long call(String name, long[] x, ArmRuntime.State state) {
    long handle = x[0];
    if (name.equals("ANativeWindow_fromSurface")) {
      if (handle != state.env || !(state.refs.ref(x[1]) instanceof Vm.Obj obj)
          || !obj.type.equals(GuestSurface.SURFACE) || !(obj.data instanceof GuestSurface surface)
          || !surface.valid()) return 0;
      for (var item : windows.entrySet()) if (item.getValue().surface == surface) {
        item.getValue().references++;
        return item.getKey();
      }
      handle = mem.allocate(8);
      windows.put(handle, new Window(surface));
      return handle;
    }
    Window window = windows.get(handle);
    if (window == null) return -22;
    switch (name) {
      case "ANativeWindow_acquire": window.references++; return 0;
      case "ANativeWindow_release":
        if (--window.references == 0) {
          release(window);
          windows.remove(handle);
          mem.free(handle);
        }
        return 0;
      case "ANativeWindow_getWidth": return window.width();
      case "ANativeWindow_getHeight": return window.height();
      case "ANativeWindow_getFormat": return window.format;
      case "ANativeWindow_setBuffersGeometry":
        // A producer can request a different resolution. Two zeroes mean follow the consumer again.
        int w = (int) x[1], h = (int) x[2], format = (int) x[3];
        if (w < 0 || h < 0 || (w == 0) != (h == 0) || format < 0 || format > 2) return -22;
        if (window.locked) return -16;
        if ((long) w * h > 16_777_216) return -12; // the same bound as GuestSurface.size
        window.requestedWidth = w;
        window.requestedHeight = h;
        window.format = format == 0 ? 1 : format; // default RGBA_8888, or RGBX_8888
        return 0;
      case "ANativeWindow_lock": return lock(window, x[1], x[2]);
      case "ANativeWindow_unlockAndPost": return post(window);
      default: throw new UnsupportedOperationException("ARM64 window " + name);
    }
  }
}
