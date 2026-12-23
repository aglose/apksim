package dev.apksim;

import android.os.Parcel;
import java.io.FileDescriptor;
import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.TreeMap;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowParcel;

/**
 * A bare file descriptor in a Parcel. Robolectric's Parcel writes the sender's own number and reads that back, so a sender
 * that closed its descriptor took the reader's file with it. As a device's, this one keeps a duplicate, closed with the
 * Parcel's data, and gives each reader another, which is the reader's to close. The numbers stand where Robolectric's do.
 */
@Implements(Parcel.class)
public class ShadowSimParcel extends ShadowParcel {
  /** A duplicate, and the Parcels that hold it (appendFrom). */
  private static final class Held {
    final FileDescriptor fd;
    int parcels = 1;

    Held(FileDescriptor fd) {
      this.fd = fd;
    }
  }

  /** What each Parcel holds, by its native pointer and then by position. Nearly always empty. */
  private static final Map<Long, TreeMap<Integer, Held>> HELD = new HashMap<>();
  private static volatile boolean any;

  @Implementation
  protected static long nativeWriteFileDescriptor(long parcel, FileDescriptor fd) {
    FileDescriptor copy;
    try {
      copy = Descriptors.owning(Descriptors.dup(fd == null ? new FileDescriptor() : fd));
    } catch (IOException e) {
      throw new RuntimeException("Not a file descriptor to write to a Parcel", e);
    }
    int at = nativeDataPosition(parcel);
    long answer = ShadowParcel.nativeWriteFileDescriptor(parcel, copy);
    hold(parcel, at, new Held(copy));
    return answer;
  }

  /** Null for what is no descriptor, as on a device. */
  @Implementation
  protected static FileDescriptor nativeReadFileDescriptor(long parcel) {
    int at = nativeDataPosition(parcel);
    int number = nativeReadInt(parcel);
    synchronized (HELD) {
      TreeMap<Integer, Held> here = HELD.get(parcel);
      Held h = here == null ? null : here.get(at);
      if (h == null || Descriptors.number(h.fd) != number) return null;
      try {
        return Descriptors.owning(Descriptors.dup(h.fd));
      } catch (IOException e) {
        return null;
      }
    }
  }

  @Implementation
  protected static void nativeAppendFrom(long parcel, long from, int offset, int length) {
    int at = nativeDataPosition(parcel);
    ShadowParcel.nativeAppendFrom(parcel, from, offset, length);
    if (!any) return;
    synchronized (HELD) {
      TreeMap<Integer, Held> there = HELD.get(from);
      if (there == null) return;
      for (Map.Entry<Integer, Held> e : new TreeMap<>(there).subMap(offset, offset + length).entrySet()) {
        e.getValue().parcels++;
        hold(parcel, at + e.getKey() - offset, e.getValue());
      }
    }
  }

  @Implementation
  protected static void nativeSetDataSize(long parcel, int size) {
    ShadowParcel.nativeSetDataSize(parcel, size);
    letGo(parcel, size);
  }

  @Implementation
  protected static void nativeFreeBuffer(long parcel) {
    ShadowParcel.nativeFreeBuffer(parcel);
    letGo(parcel, 0);
  }

  @Implementation
  protected static void nativeDestroy(long parcel) {
    ShadowParcel.nativeDestroy(parcel);
    letGo(parcel, 0);
  }

  /** Between tests (SimRunner), with Robolectric's own Parcels. */
  static void resetSim() {
    synchronized (HELD) {
      for (Long parcel : HELD.keySet().toArray(new Long[0])) letGo(parcel, 0);
    }
  }

  private static void hold(long parcel, int at, Held h) {
    synchronized (HELD) {
      letGo(HELD.computeIfAbsent(parcel, p -> new TreeMap<>()).put(at, h));
      any = true;
    }
  }

  /** What [parcel] holds from [size] on. */
  private static void letGo(long parcel, int size) {
    if (!any) return;
    synchronized (HELD) {
      TreeMap<Integer, Held> here = HELD.get(parcel);
      if (here == null) return;
      Map<Integer, Held> gone = here.tailMap(size);
      gone.values().forEach(ShadowSimParcel::letGo);
      gone.clear();
      if (here.isEmpty()) HELD.remove(parcel);
      any = !HELD.isEmpty();
    }
  }

  private static void letGo(Held h) {
    if (h == null || --h.parcels > 0) return;
    try {
      Descriptors.close(h.fd);
    } catch (IOException ignored) {
      // Closed all the same.
    }
  }
}
