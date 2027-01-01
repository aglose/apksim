package dev.apksim;

import android.database.Cursor;
import android.database.CursorWindow;
import android.os.Parcel;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowNativeCursorWindow;
import org.robolectric.util.ReflectionHelpers;
import org.robolectric.util.ReflectionHelpers.ClassParameter;

/**
 * A CursorWindow can go through a Parcel. The framework's native code writes to a native Parcel, which Robolectric's is
 * not, so writing or reading one ended the process with SIGSEGV. A device shares the window's memory and the reader
 * cannot write to it; here the reader gets a copy of the cells, which is the same to an app that reads.
 */
@Implements(value = CursorWindow.class, isInAndroidSdk = false, callNativeMethodsByDefault = true)
public class ShadowSimCursorWindow extends ShadowNativeCursorWindow {
  /** What a row, and each of its cells, may take in the window beside the text and blobs. */
  private static final int ROW_BYTES = 32;
  private static final int CELL_BYTES = 16;

  @Implementation
  protected static void nativeWriteToParcel(long window, Parcel out) {
    int rows = call("nativeGetNumRows", window);
    int columns = rows == 0 ? 0 : columns(window);
    out.writeString(call("nativeGetName", window));
    out.writeInt(rows);
    out.writeInt(columns);
    int sizeAt = out.dataPosition();
    out.writeInt(0);
    long size = 16 * 1024 + (long) rows * (ROW_BYTES + (long) columns * CELL_BYTES);
    for (int row = 0; row < rows; row++) {
      for (int column = 0; column < columns; column++) {
        int type = cell("nativeGetType", window, row, column);
        out.writeInt(type);
        switch (type) {
          case Cursor.FIELD_TYPE_INTEGER -> out.writeLong(cell("nativeGetLong", window, row, column));
          case Cursor.FIELD_TYPE_FLOAT -> out.writeDouble(cell("nativeGetDouble", window, row, column));
          case Cursor.FIELD_TYPE_STRING -> {
            String s = cell("nativeGetString", window, row, column);
            size += 3L * s.length() + 1;
            out.writeString(s);
          }
          case Cursor.FIELD_TYPE_BLOB -> {
            byte[] b = cell("nativeGetBlob", window, row, column);
            size += b.length;
            out.writeByteArray(b);
          }
          default -> { }
        }
      }
    }
    int end = out.dataPosition();
    out.setDataPosition(sizeAt);
    out.writeInt((int) Math.min(size, Integer.MAX_VALUE));
    out.setDataPosition(end);
  }

  @Implementation
  protected static long nativeCreateFromParcel(Parcel in) {
    String name = in.readString();
    int rows = in.readInt();
    int columns = in.readInt();
    long window = ReflectionHelpers.callStaticMethod(CursorWindow.class, "nativeCreate",
        ClassParameter.from(String.class, name), ClassParameter.from(int.class, in.readInt()));
    boolean ok = columns == 0 || ReflectionHelpers.<Boolean>callStaticMethod(CursorWindow.class, "nativeSetNumColumns",
        ClassParameter.from(long.class, window), ClassParameter.from(int.class, columns));
    for (int row = 0; ok && row < rows; row++) {
      ok = call("nativeAllocRow", window);
      for (int column = 0; ok && column < columns; column++) {
        ok = switch (in.readInt()) {
          case Cursor.FIELD_TYPE_INTEGER -> put("nativePutLong", window, long.class, in.readLong(), row, column);
          case Cursor.FIELD_TYPE_FLOAT -> put("nativePutDouble", window, double.class, in.readDouble(), row, column);
          case Cursor.FIELD_TYPE_STRING -> put("nativePutString", window, String.class, in.readString(), row, column);
          case Cursor.FIELD_TYPE_BLOB -> put("nativePutBlob", window, byte[].class, in.createByteArray(), row, column);
          default -> cell("nativePutNull", window, row, column);
        };
      }
    }
    if (!ok) {
      call("nativeDispose", window);
      throw new IllegalStateException("could not copy CursorWindow " + name + " of " + rows + " rows");
    }
    return window;
  }

  /** The window does not say how many columns it has; a long past the last one cannot be read. */
  private static int columns(long window) {
    int n = 0;
    while (ShadowSimCursorWindow.<Integer>cell("nativeGetType", window, 0, n) != Cursor.FIELD_TYPE_NULL || readable(window, n)) n++;
    return n;
  }

  private static boolean readable(long window, int column) {
    try {
      cell("nativeGetLong", window, 0, column);
      return true;
    } catch (IllegalStateException pastTheLast) {
      return false;
    }
  }

  private static <T> T call(String method, long window) {
    return ReflectionHelpers.callStaticMethod(CursorWindow.class, method, ClassParameter.from(long.class, window));
  }

  private static <T> T cell(String method, long window, int row, int column) {
    return ReflectionHelpers.callStaticMethod(CursorWindow.class, method, ClassParameter.from(long.class, window),
        ClassParameter.from(int.class, row), ClassParameter.from(int.class, column));
  }

  private static <V> boolean put(String method, long window, Class<V> type, V value, int row, int column) {
    return ReflectionHelpers.callStaticMethod(CursorWindow.class, method, ClassParameter.from(long.class, window),
        ClassParameter.from(type, value), ClassParameter.from(int.class, row), ClassParameter.from(int.class, column));
  }
}
