package android.os;

import dev.apksim.art.ServicePlugins;
import java.util.List;

/** Plugin-side Java signatures for the engine's Parcel. All operations use the original guest storage. */
public final class Parcel {
  private final ServicePlugins.Parcel peer;

  private Parcel(ServicePlugins.Parcel peer) { this.peer = peer; }
  public static Parcel wrap(ServicePlugins.Parcel peer) { return peer == null ? null : new Parcel(peer); }
  public static Parcel obtain() { return wrap(Looper.host.obtain()); }
  public static Parcel obtain(IBinder binder) { return obtain(); }
  public ServicePlugins.Parcel peer() { return peer; }
  public void recycle() { peer.call("recycle()V"); }
  public int dataPosition() { return (int) peer.call("dataPosition()I"); }
  public int dataAvail() { return (int) peer.call("dataAvail()I"); }
  public int dataSize() { return (int) peer.call("dataSize()I"); }
  public void setDataPosition(int value) { peer.call("setDataPosition(I)V", value); }
  public void setDataSize(int value) { peer.call("setDataSize(I)V", value); }
  public byte[] marshall() { return (byte[]) peer.call("marshall()[B"); }
  public void unmarshall(byte[] bytes, int offset, int count) { peer.call("unmarshall([BII)V", bytes, offset, count); }
  public void writeInterfaceToken(String name) { peer.call("writeInterfaceToken(Ljava/lang/String;)V", name); }
  public void enforceInterface(String name) { peer.call("enforceInterface(Ljava/lang/String;)V", name); }
  public void enforceNoDataAvail() { peer.call("enforceNoDataAvail()V"); }
  public void writeNoException() { peer.call("writeNoException()V"); }
  public void writeException(Exception e) { peer.writeExceptionValue(e instanceof RuntimeException re ? re : new RuntimeException(e)); }
  public void readException() { peer.call("readException()V"); }
  public void writeInt(int value) { peer.call("writeInt(I)V", value); }
  public int readInt() { return (int) peer.call("readInt()I"); }
  public void writeLong(long value) { peer.call("writeLong(J)V", value); }
  public long readLong() { return (long) peer.call("readLong()J"); }
  public void writeBoolean(boolean value) { writeInt(value ? 1 : 0); }
  public boolean readBoolean() { return readInt() != 0; }
  public void writeByte(byte value) { writeInt(value); }
  public byte readByte() { return (byte) readInt(); }
  public void writeFloat(float value) { writeInt(Float.floatToRawIntBits(value)); }
  public float readFloat() { return Float.intBitsToFloat(readInt()); }
  public void writeDouble(double value) { writeLong(Double.doubleToRawLongBits(value)); }
  public double readDouble() { return Double.longBitsToDouble(readLong()); }
  public void writeString(String value) { peer.call("writeString(Ljava/lang/String;)V", value); }
  public String readString() { return (String) peer.call("readString()Ljava/lang/String;"); }
  public void writeByteArray(byte[] bytes) { peer.call("writeByteArray([B)V", (Object) bytes); }
  public void writeByteArray(byte[] bytes, int offset, int count) { peer.call("writeByteArray([BII)V", bytes, offset, count); }
  public byte[] createByteArray() { return (byte[]) peer.call("createByteArray()[B"); }
  public void writeIntArray(int[] values) { peer.call("writeIntArray([I)V", (Object) values); }
  public int[] createIntArray() { return (int[]) peer.call("createIntArray()[I"); }
  public void writeLongArray(long[] values) { peer.call("writeLongArray([J)V", (Object) values); }
  public long[] createLongArray() { return (long[]) peer.call("createLongArray()[J"); }
  public void writeFloatArray(float[] values) { peer.call("writeFloatArray([F)V", (Object) values); }
  public float[] createFloatArray() { return (float[]) peer.call("createFloatArray()[F"); }
  public void writeDoubleArray(double[] values) { peer.call("writeDoubleArray([D)V", (Object) values); }
  public double[] createDoubleArray() { return (double[]) peer.call("createDoubleArray()[D"); }
  public void writeBooleanArray(boolean[] values) { peer.call("writeBooleanArray([Z)V", (Object) values); }
  public boolean[] createBooleanArray() { return (boolean[]) peer.call("createBooleanArray()[Z"); }
  public void writeStringArray(String[] values) { peer.call("writeStringArray([Ljava/lang/String;)V", (Object) values); }
  public String[] createStringArray() { return (String[]) peer.call("createStringArray()[Ljava/lang/String;"); }
  public void writeStringList(List<String> values) { peer.call("writeStringList(Ljava/util/List;)V", values); }
  @SuppressWarnings("unchecked")
  public List<String> createStringArrayList() { return (List<String>) peer.call("createStringArrayList()Ljava/util/ArrayList;"); }
}
