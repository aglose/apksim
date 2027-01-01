package dev.apksim;

import android.os.IBinder;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

/**
 * Play services' SafeParcelable format, written and read without its classes: an object is a header and numbered
 * fields, each with its size. The numbers are in the client library's {@code @SafeParcelable.Field} annotations.
 */
final class SafeParcels {
  private static final int SAFE_PARCEL_MAGIC = 0x4f45;

  private SafeParcels() {}

  static int beginSafeParcel(Parcel p) {
    p.writeInt(0xFFFF0000 | SAFE_PARCEL_MAGIC);
    int pos = p.dataPosition();
    p.writeInt(0);
    return pos;
  }

  static void finishSafeParcel(Parcel p, int pos) {
    int end = p.dataPosition();
    p.setDataPosition(pos);
    p.writeInt(end - pos - 4);
    p.setDataPosition(end);
  }

  static int beginField(Parcel p, int fieldId) {
    p.writeInt(0xFFFF0000 | (fieldId & 0xFFFF));
    int pos = p.dataPosition();
    p.writeInt(0);
    return pos;
  }

  static void finishField(Parcel p, int pos) {
    int end = p.dataPosition();
    p.setDataPosition(pos);
    p.writeInt(end - pos - 4);
    p.setDataPosition(end);
  }

  static void writeIntField(Parcel p, int fieldId, int val) {
    p.writeInt((4 << 16) | (fieldId & 0xFFFF));
    p.writeInt(val);
  }

  static void writeLongField(Parcel p, int fieldId, long val) {
    p.writeInt((8 << 16) | (fieldId & 0xFFFF));
    p.writeLong(val);
  }

  static void writeBoolField(Parcel p, int fieldId, boolean val) {
    p.writeInt((4 << 16) | (fieldId & 0xFFFF));
    p.writeInt(val ? 1 : 0);
  }

  static void writeStringField(Parcel p, int fieldId, String val) {
    if (val == null) return;
    int pos = beginField(p, fieldId);
    p.writeString(val);
    finishField(p, pos);
  }

  static void writeByteArrayField(Parcel p, int fieldId, byte[] val) {
    if (val == null) return;
    int pos = beginField(p, fieldId);
    p.writeByteArray(val);
    finishField(p, pos);
  }

  static void writeParcelableField(Parcel p, int fieldId, Consumer<Parcel> writer) {
    int pos = beginField(p, fieldId);
    writer.accept(p);
    finishField(p, pos);
  }

  static <T> void writeListField(Parcel p, int fieldId, List<T> items, java.util.function.BiConsumer<Parcel, T> writer) {
    int pos = beginField(p, fieldId);
    p.writeInt(items.size());
    for (T item : items) {
      int sizePos = p.dataPosition();
      p.writeInt(0);
      int start = p.dataPosition();
      writer.accept(p, item);
      int end = p.dataPosition();
      p.setDataPosition(sizePos);
      p.writeInt(end - start);
      p.setDataPosition(end);
    }
    finishField(p, pos);
  }

  /** The fields of one object read from a Parcel; the readers answer null (or the default) for a field left out. */
  static final class Fields {
    private final Parcel parcel;
    private final Map<Integer, Integer> positions = new HashMap<>();
    private final Map<Integer, Integer> sizes = new HashMap<>();

    private Fields(Parcel parcel) {
      this.parcel = parcel;
    }

    private boolean at(int field) {
      Integer pos = positions.get(field);
      if (pos == null || sizes.get(field) == 0) return false;
      parcel.setDataPosition(pos);
      return true;
    }

    String string(int field) {
      return at(field) ? parcel.readString() : null;
    }

    byte[] bytes(int field) {
      return at(field) ? parcel.createByteArray() : null;
    }

    IBinder binder(int field) {
      return at(field) ? parcel.readStrongBinder() : null;
    }

    android.os.Bundle bundle(int field, ClassLoader loader) {
      return at(field) ? parcel.readBundle(loader) : null;
    }

    <T> T parcelable(int field, Parcelable.Creator<T> creator) {
      return at(field) ? creator.createFromParcel(parcel) : null;
    }

    <T> List<T> list(int field, Parcelable.Creator<T> creator) {
      List<T> out = new ArrayList<>();
      if (!at(field)) return out;
      int count = parcel.readInt();
      for (int i = 0; i < count; i++) {
        if (parcel.readInt() != 0) out.add(creator.createFromParcel(parcel));
      }
      return out;
    }
  }

  /** Reads an AIDL argument: null for a null one. The Parcel is left after it once the fields have been read. */
  static Fields readArgument(Parcel p) {
    return p.dataAvail() < 4 || p.readInt() == 0 ? null : read(p);
  }

  static Fields read(Parcel p) {
    int header = p.readInt();
    if ((header & 0xFFFF) != SAFE_PARCEL_MAGIC) return null;
    int size = (header >>> 16) == 0xFFFF ? p.readInt() : (header >>> 16);
    int end = p.dataPosition() + size;
    Fields f = new Fields(p);
    while (p.dataPosition() < end) {
      int fieldHeader = p.readInt();
      int fieldSize = (fieldHeader >>> 16) == 0xFFFF ? p.readInt() : (fieldHeader >>> 16);
      f.positions.put(fieldHeader & 0xFFFF, p.dataPosition());
      f.sizes.put(fieldHeader & 0xFFFF, fieldSize);
      p.setDataPosition(p.dataPosition() + fieldSize);
    }
    return f;
  }
}
