package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.awt.image.BufferedImage;
import java.util.Collections;
import java.util.Set;
import java.util.WeakHashMap;

/** SurfaceTexture and the Surfaces an app makes itself. A standalone texture latches the latest
 * posted frame when its consumer calls updateTexImage with the attached GL context current. */
final class Textures {
  static final String TYPE = Surfaces.TEXTURE;
  record Frame(int width, int height, int[] pixels, long timestamp) {}
  private record Listener(Object callback, Object handler) {}

  /** A texture that no view owns. */
  private static final class Queue {
    int width = 1, height = 1;
    boolean detached;
    volatile boolean released;
    volatile Listener listener;
    volatile Frame latest, current;
    Gles.Target context;
    int texture;
    final Set<GuestSurface> producers = Collections.newSetFromMap(new WeakHashMap<>()); // kept by what draws into them
  }

  private Textures() {}

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(GuestSurface.SURFACE)) {
      if (method.equals("<init>(" + TYPE + ")V")) return surface(vm, self, (Obj) a[0]);
      if (method.equals("readFromParcel(Landroid/os/Parcel;)V")) {
        readSurface(vm, self, Parcels.of(a[0]));
        return null;
      }
      if (self != null && self.data == null) {
        if (method.equals("isValid()Z")) return 0;
        if (method.equals("release()V")) return null;
        if (method.startsWith("unlockCanvasAndPost(") && a[0] instanceof Obj c && c.data instanceof GuestCanvas canvas && canvas.letGo) GuestSurface.close(canvas);
        if (method.startsWith("lock") || method.startsWith("unlockCanvasAndPost(") || method.startsWith("setFrameRate(") || method.startsWith("clearFrameRate("))
          throw new Vm.Thrown(new IllegalStateException("Surface has already been released."));
      }
      return Platform.MISSING;
    }
    String name = method.substring(0, method.indexOf('('));
    if (name.equals("<init>")) {
      Queue created = new Queue();
      if (method.startsWith("<init>(I")) created.texture = (int) a[0];
      else created.detached = true;
      self.data = created;
      return null;
    }
    if (self == null || !(self.data instanceof Queue) && !(self.data instanceof Surfaces.Texture)) return Platform.MISSING;
    Queue q = self.data instanceof Queue own ? own : null;
    switch (name) {
      case "setDefaultBufferSize" -> {
        if (self.data instanceof Surfaces.Texture view) view.setDefaultBufferSize((int) a[0], (int) a[1]);
        else synchronized (q) {
          q.width = (int) a[0];
          q.height = (int) a[1];
          for (GuestSurface s : q.producers) s.follow(q.width, q.height);
        }
      }
      case "setOnFrameAvailableListener" -> {
        if (q == null) return Platform.MISSING; // the view listens, and tells through its own listener
        q.listener = a[0] == null ? null : new Listener(a[0], a.length > 1 ? a[1] : null);
      }
      case "release" -> {
        if (q != null) synchronized (q) {
          q.released = true;
          for (GuestSurface s : q.producers) s.follow(0, 0);
          q.producers.clear();
          q.latest = q.current = null;
          q.context = null;
          q.listener = null;
        }
      }
      case "isReleased" -> { return q != null && q.released ? 1 : 0; }
      case "getTimestamp" -> {
        Frame frame = q == null ? null : q.current;
        return frame == null ? 0L : frame.timestamp;
      }
      case "getTransformMatrix" -> {
        float[] m = (float[]) a[0];
        if (m.length != 16) throw new Vm.Thrown(new IllegalArgumentException());
        java.util.Arrays.fill(m, 0);
        m[0] = m[5] = m[10] = m[15] = 1;
        // Producer rows run top to bottom. GL texture coordinates start at the bottom.
        if (q != null && q.current != null) { m[5] = -1; m[13] = 1; }
      }
      case "updateTexImage", "attachToGLContext", "detachFromGLContext" -> {
        SoftwareEgl.Context c = vm.framework.graphics.egl.currentContext();
        if (c == null) c = vm.framework.graphics.legacyEgl.currentContext();
        if (q != null && c != null && bind(q, c.target(), name, a)) return null;
        // A detached texture (SurfaceTexture(boolean) or after detachFromGLContext) latches without a GL context,
        // matching ShadowSimSurfaceTexture even if released or its producer Surface was already released.
        if (name.equals("updateTexImage") && c == null && q != null && q.detached && q.texture == 0) {
          synchronized (q) {
            if (!q.released && q.latest != null) q.current = q.latest;
            return null;
          }
        }
        if (name.equals("updateTexImage"))
          throw new Vm.Thrown(new IllegalStateException("Unable to update texture contents (see logcat for details)"));
        throw new Vm.Thrown(new RuntimeException("Error during " + name + " (see logcat for details)"));
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static boolean bind(Queue q, Gles.Target context, String name, Object[] args) {
    synchronized (q) {
      if (q.released || q.context != null && q.context != context) return false;
      if (name.equals("attachToGLContext")) {
        int id = (int) args[0];
        if (q.texture != 0 || !context.external(id, q.current)) return false;
        q.texture = id;
        q.detached = false;
      } else if (name.equals("detachFromGLContext")) {
        if (q.texture == 0) return false;
        context.deleteTexture(q.texture);
        q.texture = 0;
        q.detached = true;
        q.context = null;
        return true;
      } else {
        Frame frame = q.latest;
        if (!context.external(q.texture, frame)) return false;
        q.current = frame;
      }
      q.context = context;
      return true;
    }
  }

  private static Object surface(Vm vm, Obj self, Obj texture) {
    if (texture == null) throw new Vm.Thrown(new IllegalArgumentException("surfaceTexture must not be null"));
    if (texture.data instanceof Surfaces.Texture view) view.produce(self);
    else if (texture.data instanceof Queue q) synchronized (q) {
      GuestSurface made = new GuestSurface(vm, q.released ? 0 : q.width, q.released ? 0 : q.height,
          GuestSurface.ConsumerType.TEXTURE, (frame, time) -> arrived(vm, texture, q, frame, time));
      made.standaloneTexture = true;
      made.producer(self, texture);
      if (!q.released) q.producers.add(made);
    } else throw new UnsupportedOperationException(GuestSurface.SURFACE + ".<init>(" + TYPE + ")V of a texture without a queue");
    return null;
  }

  /** Each read makes its own producer for the same queue, or shares one that is no texture's. The parcel can outlive the sender. */
  static Obj readSurface(Vm vm, Obj into, Parcels parcel) {
    Object saved = parcel.readObject(vm);
    if (into.data instanceof GuestSurface old) old.release(into);
    into.data = null;
    if (saved instanceof Obj object) {
      if (object.type.equals(TYPE)) {
        if (!(object.data instanceof Surfaces.Texture view) || view.getSurfaceTexture() == object)
          surface(vm, into, object);
      } else if (object.type.equals(GuestSurface.SURFACE)) into.data = object.data;
    }
    return into;
  }

  private static void arrived(Vm vm, Obj texture, Queue q, BufferedImage frame, long time) {
    // GuestSurface reuses this buffer. Publish an immutable snapshot before waking the consumer.
    int[] pixels = ((java.awt.image.DataBufferInt) frame.getRaster().getDataBuffer()).getData();
    q.latest = new Frame(frame.getWidth(), frame.getHeight(), pixels.clone(), time);
    Listener listener = q.listener;
    if (listener == null) return;
    Runnable tell = () -> {
      if (q.listener == listener) vm.call(listener.callback, "onFrameAvailable", "(" + TYPE + ")V", texture);
    };
    if (listener.handler == null) vm.framework.loopers.postMain(tell);
    else vm.call(listener.handler, "post", "(Ljava/lang/Runnable;)Z", vm.framework.loopers.task(tell));
  }

  /** The Surface an image reader hands to producers. Its planes are in Android byte order. */
  static Obj reader(Vm vm, Object reader, int width, int height) {
    int format = (int) vm.call(reader, "getImageFormat", "()I");
    GuestSurface surface = new GuestSurface(vm, width, height, GuestSurface.ConsumerType.IMAGE_READER,
        (frame, time) -> vm.call(reader, "posted", "([BIIJ)V", bytes(frame, format), frame.getWidth(), frame.getHeight(), time));
    surface.reader = reader;
    surface.readerFormat = format;
    return surface.surface;
  }

  static byte[] bytes(BufferedImage frame, int format) {
    if (format == 35) return CameraFrames.yuv(frame); // YUV_420_888, the reader exposes NV21 as three planes
    int[] in = ((java.awt.image.DataBufferInt) frame.getRaster().getDataBuffer()).getData();
    if (format == 4) { // RGB_565
      byte[] out = new byte[in.length * 2];
      var to = java.nio.ByteBuffer.wrap(out).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer();
      for (int p : in) to.put((short) ((p >>> 8 & 0xf800) | (p >>> 5 & 0x7e0) | (p >>> 3 & 31)));
      return out;
    }
    int opaque = format == 2 ? 0xff000000 : 0; // RGBX_8888
    byte[] out = new byte[in.length * 4];
    var to = java.nio.ByteBuffer.wrap(out).order(java.nio.ByteOrder.LITTLE_ENDIAN).asIntBuffer();
    for (int i = 0; i < in.length; i++) to.put(i, opaque | in[i] & 0xff00ff00 | (in[i] & 255) << 16 | in[i] >>> 16 & 255);
    return out;
  }
}
