package dev.apksim.video;

import static org.robolectric.util.reflector.Reflector.reflector;

import android.hardware.HardwareBuffer;
import android.os.Parcel;
import dalvik.system.VMRuntime;
import java.lang.ref.WeakReference;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowHardwareBuffer;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;
import org.robolectric.util.reflector.Accessor;
import org.robolectric.util.reflector.Direct;
import org.robolectric.util.reflector.ForType;

/**
 * A HardwareBuffer with pixels: a {@link GraphicFrame}, held until close. Robolectric's keeps only the numbers it was
 * created with, has one id (0) for all of them and refuses usages Android added after 9 (composer overlay, front
 * buffer). Every HardwareBuffer has a handle of its own, as several may be made of one buffer.
 */
@Implements(value = HardwareBuffer.class, isInAndroidSdk = false)
public class ShadowSimHardwareBuffer extends ShadowHardwareBuffer {
  private static final AtomicLong NEXT = new AtomicLong();
  private static final ConcurrentHashMap<Long, GraphicFrame> FRAMES = new ConcurrentHashMap<>();
  /** Every open buffer by its id: a parcelled HardwareBuffer is the same buffer to who reads it. */
  private static final ConcurrentHashMap<Long, WeakReference<GraphicFrame>> BY_ID = new ConcurrentHashMap<>();

  @RealObject private HardwareBuffer real;

  /** The frame [buffer] holds, or null for one that is closed. Not retained. */
  static GraphicFrame frame(HardwareBuffer buffer) {
    long handle = buffer == null ? 0 : reflector(HardwareBufferReflector.class, buffer).getNativeObject();
    return handle == 0 ? null : FRAMES.get(handle);
  }

  static HardwareBuffer of(GraphicFrame frame) {
    return ReflectionHelpers.callConstructor(HardwareBuffer.class, ClassParameter.from(long.class, hold(frame.retain())));
  }

  private static long hold(GraphicFrame frame) {
    if (frame == null) return 0;
    long handle = NEXT.incrementAndGet();
    FRAMES.put(handle, frame);
    BY_ID.put(frame.id, new WeakReference<>(frame));
    // The framework's registry tells the runtime what a buffer takes only with a free function (nGetNativeFinalizer).
    VMRuntime.getRuntime().registerNativeAllocation(GraphicFrame.size(frame.width, frame.height, frame.layers, frame.format));
    return handle;
  }

  private static GraphicFrame at(long handle) {
    GraphicFrame f = FRAMES.get(handle);
    if (f == null) throw new IllegalStateException("This HardwareBuffer has been closed and its buffer let go");
    return f;
  }

  /** Also from the finalizer, for one the app did not close. */
  @Implementation
  protected void close() {
    long handle = reflector(HardwareBufferReflector.class, real).getNativeObject();
    reflector(HardwareBufferReflector.class, real).close();
    GraphicFrame f = handle == 0 ? null : FRAMES.remove(handle);
    if (f == null) return;
    if (!FRAMES.containsValue(f)) BY_ID.remove(f.id);
    f.release();
  }

  /** None: the buffer is Java's, and goes with {@link #close}. */
  @Implementation
  protected static long nGetNativeFinalizer() {
    return 0;
  }

  @Implementation
  protected static long nCreateHardwareBuffer(int width, int height, int format, int layers, long usage) {
    return hold(GraphicFrame.allocate(width, height, layers, format, usage));
  }

  @Implementation
  protected static boolean nIsSupported(int width, int height, int format, int layers, long usage) {
    long size = GraphicFrame.size(width, height, layers, format);
    return size > 0 && size <= Integer.MAX_VALUE;
  }

  @Implementation
  protected static void nWriteHardwareBufferToParcel(long handle, Parcel dest) {
    GraphicFrame f = at(handle);
    dest.writeLong(f.id);
    dest.writeInt(f.width);
    dest.writeInt(f.height);
    dest.writeInt(f.format);
    dest.writeInt(f.layers);
    dest.writeLong(f.usage);
  }

  /** The same buffer in the process that wrote it, else (another app's) an empty one like it. */
  @Implementation
  protected static long nReadHardwareBufferFromParcel(Parcel in) {
    long id = in.readLong();
    int width = in.readInt(), height = in.readInt(), format = in.readInt(), layers = in.readInt();
    long usage = in.readLong();
    WeakReference<GraphicFrame> open = BY_ID.get(id);
    GraphicFrame f = open == null ? null : open.get();
    if (f != null) {
      try {
        return hold(f.retain());
      } catch (IllegalStateException e) {
        // let go meanwhile
      }
    }
    return nCreateHardwareBuffer(width, height, format, layers, usage);
  }

  @Implementation
  protected static int nGetWidth(long handle) {
    return at(handle).width;
  }

  @Implementation
  protected static int nGetHeight(long handle) {
    return at(handle).height;
  }

  @Implementation
  protected static int nGetFormat(long handle) {
    return at(handle).format;
  }

  @Implementation
  protected static int nGetLayers(long handle) {
    return at(handle).layers;
  }

  @Implementation
  protected static long nGetUsage(long handle) {
    return at(handle).usage;
  }

  @Implementation
  protected static long nGetId(long handle) {
    return at(handle).id;
  }

  @Implementation
  protected static long nEstimateSize(long handle) {
    GraphicFrame f = at(handle);
    return GraphicFrame.size(f.width, f.height, f.layers, f.format);
  }

  @ForType(HardwareBuffer.class)
  interface HardwareBufferReflector {
    @Accessor("mNativeObject")
    long getNativeObject();

    @Direct
    void close();
  }
}
