package fixture;

import static fixture.Check.*;

import android.content.Context;
import java.io.*;
import java.lang.invoke.*;
import java.lang.reflect.Array;
import java.util.Arrays;
import java.util.concurrent.atomic.*;

/** Library members that few apps use, each checked against what the JDK does. */
public final class Rest {
  volatile int number;
  volatile long large;
  volatile String text = "a";
  public static class Inner { public static class Deep {} static class Hidden {} }

  public static void run(Context context) throws Throwable {
    updaters();
    handles();
    classes(context);
    primitives(context);
  }

  private static void updaters() {
    Rest o = new Rest();
    AtomicIntegerFieldUpdater<Rest> i = AtomicIntegerFieldUpdater.newUpdater(Rest.class, "number");
    AtomicLongFieldUpdater<Rest> l = AtomicLongFieldUpdater.newUpdater(Rest.class, "large");
    AtomicReferenceFieldUpdater<Rest, String> r = AtomicReferenceFieldUpdater.newUpdater(Rest.class, String.class, "text");
    same(3, i.updateAndGet(o, n -> n + 3));
    same(3, i.getAndUpdate(o, n -> n * 2));
    same(16, i.accumulateAndGet(o, 10, Integer::sum));
    same(1L << 40, l.accumulateAndGet(o, 1L << 40, Math::max));
    same(1L << 40, l.getAndUpdate(o, n -> -n));
    same("ab", r.updateAndGet(o, s -> s + "b"));
    same("ab", r.getAndAccumulate(o, "c", String::concat));
    same("abc", o.text);
  }

  static int add(int a, int b) { return a + b; }
  static String join(Object a, String b) { return a + "/" + b; }
  static String failed(IllegalStateException e, String s) { return e.getMessage() + s; }
  static String fail(String s) { throw new IllegalStateException("no "); }
  static int cleaned(Throwable t, int result, int a) { return t == null ? result * 100 : -1; }
  private static void handles() throws Throwable {
    MethodHandles.Lookup in = MethodHandles.lookup();
    MethodType ints = MethodType.methodType(int.class, int.class, int.class), strings = MethodType.methodType(String.class, String.class);
    MethodHandle add = in.findStatic(Rest.class, "add", ints), join = in.findStatic(Rest.class, "join", MethodType.methodType(String.class, Object.class, String.class));
    same(5, (int) MethodHandles.permuteArguments(add, MethodType.methodType(int.class, int.class, int.class), 1, 0).invokeExact(2, 3));
    same(4, (int) MethodHandles.permuteArguments(add, MethodType.methodType(int.class, int.class), 0, 0).invokeExact(2));
    same(3, (int) MethodHandles.explicitCastArguments(add, MethodType.methodType(int.class, double.class, long.class)).invokeExact(1.9, 2L));
    same(9, (int) MethodHandles.foldArguments(MethodHandles.dropArguments(add, 2, int.class), MethodHandles.insertArguments(add, 0, 3)).invoke(3, 5));
    same("7/x", (String) MethodHandles.collectArguments(join, 0, add.asType(MethodType.methodType(Object.class, int.class, int.class))).invokeExact(3, 4, "x"));
    MethodHandle caught = MethodHandles.catchException(in.findStatic(Rest.class, "fail", strings), IllegalStateException.class,
        in.findStatic(Rest.class, "failed", MethodType.methodType(String.class, IllegalStateException.class, String.class)));
    same("no way", (String) caught.invokeExact("way"));
    same(500, (int) MethodHandles.tryFinally(add, in.findStatic(Rest.class, "cleaned", MethodType.methodType(int.class, Throwable.class, int.class, int.class))).invokeExact(2, 3));
    int[] numbers = {1, 2};
    MethodHandles.arrayElementSetter(int[].class).invokeExact(numbers, 1, 8);
    same(8, (int) MethodHandles.arrayElementGetter(int[].class).invokeExact(numbers, 1));
    same(5, (int) MethodHandles.invoker(ints).invokeExact(add, 2, 3));
    same(0L, (long) MethodHandles.zero(long.class).invokeExact());
    same(3, ((String[]) MethodHandles.arrayConstructor(String[].class).invoke(3)).length);
    same("(int)Object", MethodType.methodType(String.class, int.class).erase().toString().replace("java.lang.", ""));
    same("(Integer)String", MethodType.methodType(String.class, int.class).wrap().toString().replace("java.lang.", ""));
    same(ints, ints.wrap().unwrap());
    VarHandle elements = MethodHandles.arrayElementVarHandle(int[].class);
    yes(elements.isAccessModeSupported(VarHandle.AccessMode.GET_AND_ADD), "modes");
    same(8, (int) elements.getAndBitwiseXorAcquire(numbers, 1, 1));
    same(9, (int) elements.compareAndExchange(numbers, 1, 9, 4));
    same(4, (int) elements.getOpaque(numbers, 1));
  }

  private static void classes(Context context) throws Exception {
    same("[class fixture.Rest$Inner]", Arrays.toString(Rest.class.getClasses()));
    same(Rest.class, Inner.Deep.class.getNestHost());
    yes(Inner.Deep.class.isNestmateOf(Inner.Hidden.class) && !Rest.class.isNestmateOf(Check.class), "nests");
    yes(Arrays.asList(Rest.class.getNestMembers()).contains(Inner.Hidden.class), "members");
    java.util.ResourceBundle.clearCache();
  }

  private static void primitives(Context context) throws Exception {
    Object[] arrays = {new boolean[1], new byte[1], new char[1], new short[1], new int[1], new long[1], new float[1], new double[1]};
    Array.setBoolean(arrays[0], 0, true);
    Array.setByte(arrays[1], 0, (byte) -2);
    Array.setChar(arrays[2], 0, 'q');
    Array.setShort(arrays[3], 0, (short) -300);
    Array.setInt(arrays[4], 0, 1 << 30);
    Array.setLong(arrays[5], 0, 1L << 50);
    Array.setFloat(arrays[6], 0, 1.5f);
    Array.setDouble(arrays[7], 0, 2.5);
    yes(Array.getBoolean(arrays[0], 0), "boolean");
    same("-2 q -300 1073741824 1125899906842624 1.5 2.5", Array.getByte(arrays[1], 0) + " " + Array.getChar(arrays[2], 0) + " " + Array.getShort(arrays[3], 0) + " "
        + Array.getInt(arrays[4], 0) + " " + Array.getLong(arrays[5], 0) + " " + Array.getFloat(arrays[6], 0) + " " + Array.getDouble(arrays[7], 0));
    Array.setDouble(arrays[7], 0, 1);
    fails(IllegalArgumentException.class, () -> Array.setLong(arrays[4], 0, 1));
    File file = new File(context.getFilesDir(), "primitives");
    try (RandomAccessFile f = new RandomAccessFile(file, "rw")) {
      f.writeShort(-7); f.writeChar('z'); f.writeChars("ab"); f.writeBytes("cd"); f.writeUTF("é"); f.writeBoolean(true); f.writeByte(200); f.writeInt(-5);
      f.writeLong(1L << 60); f.writeFloat(1.25f); f.writeDouble(-0.5);
      f.seek(0);
      same(-7, (int) f.readShort());
      same('z', f.readChar());
      same("ab", "" + f.readChar() + f.readChar());
      same("cd", "" + (char) f.readUnsignedByte() + (char) f.readByte());
      same("é", f.readUTF());
      yes(f.readBoolean(), "true");
      same(200, f.readUnsignedByte());
      same("-5 1152921504606846976 1.25 -0.5", f.readInt() + " " + f.readLong() + " " + f.readFloat() + " " + f.readDouble());
      fails(EOFException.class, f::readInt);
    }
  }
}
