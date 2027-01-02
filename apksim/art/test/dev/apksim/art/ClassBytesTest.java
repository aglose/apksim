package dev.apksim.art;

import java.io.ByteArrayInputStream;
import java.io.DataInputStream;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;

/** A class file's constants: each once, whatever asks for it, and none taken for another with the same number. */
public final class ClassBytesTest {
  public static void main(String[] args) throws Exception {
    ClassBytes c = new ClassBytes(CallShapes.PACKAGE + "ClassBytesSample", "java/lang/Object", ClassBytes.SUPER | ClassBytes.PUBLIC);
    c.constructor();
    int[] once = all(c), twice = all(c);
    if (!java.util.Arrays.equals(once, twice)) throw new AssertionError("a constant was written twice");
    var distinct = new HashSet<Integer>();
    for (int i : once) if (!distinct.add(i)) throw new AssertionError("two constants share entry " + i);
    byte[] file = c.finish();
    List<String> texts = new ArrayList<>();
    DataInputStream in = new DataInputStream(new ByteArrayInputStream(file));
    in.readInt(); in.readInt();
    int size = in.readUnsignedShort();
    long wide = 0;
    float real = 0;
    int number = 0;
    for (int i = 1; i < size; i++) switch (in.readUnsignedByte()) {
      case 1 -> texts.add(in.readUTF());
      case 3 -> { if (i == once[0]) number = in.readInt(); else in.readInt(); }
      case 4 -> real = in.readFloat();
      case 5 -> { long v = in.readLong(); if (i == once[2]) wide = v; i++; }
      case 7 -> in.readUnsignedShort();
      default -> in.readInt();
    }
    if (number != 7 || real != Float.intBitsToFloat(7) || wide != -7_000_000_000L) throw new AssertionError(number + " " + real + " " + wide);
    if (new HashSet<>(texts).size() != texts.size() || !texts.contains("\u00e4\0")) throw new AssertionError(texts);
    // The JVM's own reader and verifier agree.
    java.lang.invoke.MethodHandles.lookup().defineClass(file).getDeclaredConstructor().newInstance();
    System.out.println("class file checks passed");
  }

  // The same bits as an int, a float, a long and a class or name index stay apart.
  private static int[] all(ClassBytes c) {
    return new int[]{c.integer(7), c.real(Float.intBitsToFloat(7)), c.wide(-7_000_000_000L), c.wide(7), c.integer(-7), c.utf8("7"), c.utf8("\u00e4\0"),
        c.type("a/B"), c.type("a/C"), c.member(true, "a/B", "x", "I"), c.member(false, "a/B", "x", "()V"), c.member(true, "a/C", "x", "I"),
        c.member(true, "a/B", "y", "I"), c.member(false, "a/B", "y", "()V")};
  }
}
