package dev.apksim;

import android.os.IBinder;
import android.os.Parcel;
import java.io.FileDescriptor;
import java.io.IOException;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.shadows.ShadowParcel;
import org.robolectric.util.ReflectionHelpers;

/**
 * Parcel's native half over a {@link ParcelBuffer}, which is bytes as a device's is. Robolectric's keeps a typed value for
 * each write and throws where a device answers what the bytes say (issue 1566), so none of its natives is used here.
 */
@Implements(Parcel.class)
public class ShadowSimParcel extends ShadowParcel {
  private static final Map<Long, ParcelBuffer> BUFFERS = new ConcurrentHashMap<>();
  private static final AtomicLong LAST = new AtomicLong();
  /** 'SYST', which an interface token has before its name. */
  private static final int TOKEN = 0x53595354;

  @RealObject private Parcel real;

  private static ParcelBuffer buffer(long parcel) {
    ParcelBuffer b = BUFFERS.get(parcel);
    if (b != null) return b;
    if (parcel != 0) throw new IllegalStateException("Not a Parcel's native object: " + parcel);
    return new ParcelBuffer();  // a destroyed Parcel's is null, which a device reads as empty
  }

  static ParcelBuffer buffer(Parcel parcel) {
    return buffer(ReflectionHelpers.<Long>getField(parcel, "mNativePtr"));
  }

  @Implementation
  public static long nativeCreate() {
    long parcel = LAST.incrementAndGet();
    BUFFERS.put(parcel, new ParcelBuffer());
    return parcel;
  }

  @Implementation
  protected static void nativeFreeBuffer(long parcel) {
    buffer(parcel).clear();
  }

  @Implementation
  protected static void nativeDestroy(long parcel) {
    ParcelBuffer b = BUFFERS.remove(parcel);
    if (b != null) b.clear();
  }

  @Implementation
  protected static int nativeDataSize(long parcel) {
    return buffer(parcel).size();
  }

  @Implementation
  protected static int nativeDataAvail(long parcel) {
    ParcelBuffer b = buffer(parcel);
    return b.size() - b.position();
  }

  @Implementation
  protected static int nativeDataPosition(long parcel) {
    return buffer(parcel).position();
  }

  @Implementation
  protected static int nativeDataCapacity(long parcel) {
    return buffer(parcel).capacity();
  }

  @Implementation
  protected static void nativeSetDataSize(long parcel, int size) {
    buffer(parcel).setSize(size);
  }

  @Implementation
  protected static void nativeSetDataPosition(long parcel, int position) {
    buffer(parcel).setPosition(position);
  }

  @Implementation
  protected static void nativeSetDataCapacity(long parcel, int capacity) {
    buffer(parcel).setCapacity(capacity);
  }

  @Implementation
  protected static int nativeWriteInt(long parcel, int value) {
    buffer(parcel).writeInt(value);
    return 0;
  }

  @Implementation
  protected static int nativeReadInt(long parcel) {
    return buffer(parcel).readInt();
  }

  @Implementation
  protected static int nativeWriteLong(long parcel, long value) {
    buffer(parcel).writeLong(value);
    return 0;
  }

  @Implementation
  protected static long nativeReadLong(long parcel) {
    return buffer(parcel).readLong();
  }

  @Implementation
  protected static int nativeWriteFloat(long parcel, float value) {
    buffer(parcel).writeInt(Float.floatToRawIntBits(value));
    return 0;
  }

  @Implementation
  protected static float nativeReadFloat(long parcel) {
    return Float.intBitsToFloat(buffer(parcel).readInt());
  }

  @Implementation
  protected static int nativeWriteDouble(long parcel, double value) {
    buffer(parcel).writeLong(Double.doubleToRawLongBits(value));
    return 0;
  }

  @Implementation
  protected static double nativeReadDouble(long parcel) {
    return Double.longBitsToDouble(buffer(parcel).readLong());
  }

  /** In UTF-16, as Robolectric has it; a device writes UTF-8. */
  @Implementation
  protected static void nativeWriteString8(long parcel, String value) {
    buffer(parcel).writeString(value);
  }

  @Implementation
  protected static String nativeReadString8(long parcel) {
    return buffer(parcel).readString();
  }

  @Implementation
  protected static void nativeWriteString16(long parcel, String value) {
    buffer(parcel).writeString(value);
  }

  @Implementation
  protected static String nativeReadString16(long parcel) {
    return buffer(parcel).readString();
  }

  /** Robolectric's own, and its writeBlob, write to its buffer. */
  @Implementation
  @Override
  protected void writeByteArray(byte[] bytes, int offset, int length) {
    if (bytes == null) real.writeInt(-1);
    else buffer(real).writeBytes(bytes, offset, length);
  }

  @Implementation
  @Override
  protected void writeBlob(byte[] bytes, int offset, int length) {
    writeByteArray(bytes, offset, length);
  }

  @Implementation
  protected static void nativeWriteByteArray(long parcel, byte[] bytes, int offset, int length) {
    buffer(parcel).writeBytes(bytes, offset, length);
  }

  @Implementation
  protected static byte[] nativeCreateByteArray(long parcel) {
    return buffer(parcel).readBytes();
  }

  @Implementation
  protected static boolean nativeReadByteArray(long parcel, byte[] into, int length) {
    return buffer(parcel).readBytes(into, length);
  }

  @Implementation
  protected static void nativeWriteBlob(long parcel, byte[] bytes, int offset, int length) {
    buffer(parcel).writeBytes(bytes, offset, length);
  }

  @Implementation
  protected static byte[] nativeReadBlob(long parcel) {
    return buffer(parcel).readBlob();
  }

  @Implementation
  protected static void nativeWriteStrongBinder(long parcel, IBinder binder) {
    buffer(parcel).writeBinder(binder);
  }

  @Implementation
  protected static IBinder nativeReadStrongBinder(long parcel) {
    return buffer(parcel).readBinder();
  }

  /** A duplicate, as a device's: the sender may close its own. */
  @Implementation
  protected static long nativeWriteFileDescriptor(long parcel, FileDescriptor fd) {
    ParcelBuffer b = buffer(parcel);
    FileDescriptor own;
    try {
      own = Descriptors.owning(Descriptors.dup(fd == null ? new FileDescriptor() : fd));
    } catch (IOException e) {
      throw new RuntimeException("Bad file descriptor", e);
    }
    try {
      b.writeDescriptor(own);
    } catch (RuntimeException | Error e) {
      close(own);
      throw e;
    }
    return b.position();
  }

  /** Another duplicate, the reader's to close, or null for what is no descriptor. */
  @Implementation
  protected static FileDescriptor nativeReadFileDescriptor(long parcel) {
    FileDescriptor held = buffer(parcel).readDescriptor();
    if (held == null) return null;
    try {
      return Descriptors.owning(Descriptors.dup(held));
    } catch (IOException e) {
      return null;
    }
  }

  private static void close(FileDescriptor fd) {
    try {
      Descriptors.close(fd);
    } catch (IOException ignored) {
      // Closed all the same.
    }
  }

  @Implementation
  protected static byte[] nativeMarshall(long parcel) {
    return buffer(parcel).marshall();
  }

  @Implementation
  protected static void nativeUnmarshall(long parcel, byte[] bytes, int offset, int length) {
    buffer(parcel).unmarshall(bytes, offset, length);
  }

  @Implementation
  protected static void nativeAppendFrom(long parcel, long from, int offset, int length) {
    try {
      buffer(parcel).appendFrom(buffer(from), offset, length);
    } catch (IOException e) {
      throw new RuntimeException("Bad file descriptor", e);
    }
  }

  /** The caller's strict mode policy (none here) and work source (unset) come before the token. */
  @Implementation
  protected static void nativeWriteInterfaceToken(long parcel, String name) {
    ParcelBuffer b = buffer(parcel);
    b.writeInt(0);
    b.writeInt(-1);
    b.writeInt(TOKEN);
    b.writeString(name);
  }

  @Implementation
  protected static void nativeEnforceInterface(long parcel, String name) {
    ParcelBuffer b = buffer(parcel);
    b.readInt();
    b.readInt();
    if (b.readInt() != TOKEN || !name.equals(b.readString())) {
      throw new SecurityException("Binder invocation to an incorrect interface");
    }
  }

  /** A ParcelFileDescriptor's duplicate waits in transit under [id], the int at [at]: this Parcel's until it is read. */
  static void holdTransit(Parcel parcel, int at, int id) {
    buffer(parcel).hold(at, id);
  }

  /** Between tests (SimRunner): the descriptors of Parcels nobody recycled. A thread of the last test may still use one. */
  static void resetSim() {
    BUFFERS.values().forEach(ParcelBuffer::closeDescriptors);
  }
}
