package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;

/** A minimal class-file writer: the JDK has no public one before 24. */
final class ClassBytes {
  static final int PUBLIC = 1, STATIC = 8, FINAL = 16, SUPER = 32, ABSTRACT = 0x400;

  private final ByteArrayOutputStream poolBytes = new ByteArrayOutputStream();
  private final DataOutputStream pool = new DataOutputStream(poolBytes);
  private final Map<String, Integer> texts = new HashMap<>();
  @SuppressWarnings("unchecked") private final Map<Long, Integer>[] numbers = new Map[13]; // by the entry's tag
  private int poolSize = 1;
  private final ByteArrayOutputStream fields = new ByteArrayOutputStream(), methods = new ByteArrayOutputStream();
  private int fieldCount, methodCount;
  final String name;
  private final String parent;
  private final int access;

  ClassBytes(String name, String parent, int access) {
    this.name = name;
    this.parent = parent;
    this.access = access;
  }

  private interface Body { void write(DataOutputStream out) throws IOException; }

  /** The next index, for an entry of this many slots, or a failure. */
  private int added(int size) {
    int index = poolSize;
    poolSize += size;
    if (poolSize > 65535) throw new IllegalStateException("constant pool too large");
    return index;
  }

  private static void write(DataOutputStream out, Body body) {
    try { body.write(out); }
    catch (IOException e) { throw new IllegalStateException(e); }
  }

  int utf8(String s) {
    Integer known = texts.get(s);
    if (known != null) return known;
    int index = added(1);
    poolBytes.write(1);
    write(pool, o -> o.writeUTF(s));
    texts.put(s, index);
    return index;
  }

  /**
   * An entry of numbers only, among them the indexes of other entries. Every instruction that a compiled method has for a
   * call or a field asks for four of them, nearly always known ones, so a lookup makes no strings.
   */
  private int entry(int tag, long value) {
    Map<Long, Integer> known = numbers[tag];
    if (known == null) numbers[tag] = known = new HashMap<>();
    Integer at = known.get(value);
    if (at != null) return at;
    int bytes = tag == 5 ? 8 : tag == 7 ? 2 : 4, index = added(tag == 5 ? 2 : 1);
    poolBytes.write(tag);
    for (int i = bytes - 1; i >= 0; i--) poolBytes.write((int) (value >> 8 * i));
    known.put(value, index);
    return index;
  }

  int type(String internal) { return entry(7, utf8(internal)); }
  int integer(int v) { return entry(3, v); }
  int real(float v) { return entry(4, Float.floatToRawIntBits(v)); }
  int wide(long v) { return entry(5, v); }
  private int pair(int tag, int first, int second) { return entry(tag, (long) first << 16 | second); }
  private int nameAndType(String name, String desc) { return pair(12, utf8(name), utf8(desc)); }
  int member(boolean field, String owner, String name, String desc) { return pair(field ? 9 : 10, type(owner), nameAndType(name, desc)); }
  private int interfaceMethod(String owner, String name, String desc) { return pair(11, type(owner), nameAndType(name, desc)); }

  void field(int access, String name, String desc) {
    int n = utf8(name), d = utf8(desc);
    fieldCount++;
    write(new DataOutputStream(fields), o -> {
      o.writeShort(access);
      o.writeShort(n);
      o.writeShort(d);
      o.writeShort(0);
    });
  }

  void method(int access, String name, String desc, Code code) {
    int n = utf8(name), d = utf8(desc), attribute = code == null ? 0 : utf8("Code");
    byte[] body = code == null ? null : code.attribute();
    methodCount++;
    write(new DataOutputStream(methods), o -> {
      o.writeShort(access);
      o.writeShort(n);
      o.writeShort(d);
      o.writeShort(code == null ? 0 : 1);
      if (code == null) return;
      o.writeShort(attribute);
      o.writeInt(body.length);
      o.write(body);
    });
  }

  /** A constructor without parameters that only calls the parent's. */
  void constructor() {
    Code c = new Code(1);
    c.local(0x19, 0);
    c.invoke(0xb7, parent, "<init>", "()V");
    c.op(0xb1);
    method(0, "<init>", "()V", c);
  }

  byte[] finish() {
    int self = type(name), base = type(parent);
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    write(new DataOutputStream(bytes), o -> {
      o.writeInt(0xcafebabe);
      o.writeInt(61); // Java 17
      o.writeShort(poolSize);
      poolBytes.writeTo(o);
      o.writeShort(access);
      o.writeShort(self);
      o.writeShort(base);
      o.writeShort(0);
      o.writeShort(fieldCount);
      fields.writeTo(o);
      o.writeShort(methodCount);
      methods.writeTo(o);
      o.writeShort(0);
    });
    return bytes.toByteArray();
  }

  static final class Label { int at = -1; }

  /** What {@link Code#events} tells of: a use of a local, a jump, the end of what runs on, and a use that was removed. */
  static final int LOAD = 0, STORE = 1, JUMP = 2, STOP = 3, GONE = 4;
  interface Covered { void range(int start, int end, int handler); }

  /**
   * One method's code. Every local keeps one type from the first frame on, and the operand stack is empty wherever
   * code can jump, so a single full stack map frame describes all locals and the others say "same".
   */
  final class Code {
    private record Fix(int at, int from, Label label, boolean wide) {}
    private record Range(Label start, Label end, Label handler) {}

    private byte[] b = new byte[256];
    int length, locals;
    private int stack, maxStack;
    private final List<Fix> fixes = new ArrayList<>();
    private final List<Range> ranges = new ArrayList<>();
    private final List<Label> frames = new ArrayList<>(), handlers = new ArrayList<>();
    /** Verification types of all locals, as written in a full frame, and how many. */
    private byte[] frameLocals = {};
    private int frameLocalCount;
    /** Pairs of a position and the line number that starts there. */
    private final List<int[]> lines = new ArrayList<>();
    /** For {@link LocalSharing}, three numbers each: position, kind, and the local or the index of the jump. */
    int[] events = new int[96];
    int eventCount;

    Code(int locals) { this.locals = locals; }

    void frameLocals(byte[] types, int count) {
      frameLocals = types;
      frameLocalCount = count;
    }

    void u1(int v) {
      if (length == b.length) b = Arrays.copyOf(b, length * 2);
      b[length++] = (byte) v;
    }
    void u2(int v) { u1(v >> 8); u1(v); }
    void u4(int v) { u2(v >> 16); u2(v); }

    /** Tracks the depth of the operand stack. */
    void push(int words) {
      stack += words;
      maxStack = Math.max(maxStack, stack);
    }

    private void event(int at, int kind, int of) {
      if (eventCount * 3 == events.length) events = Arrays.copyOf(events, events.length * 2);
      events[eventCount * 3] = at;
      events[eventCount * 3 + 1] = kind;
      events[eventCount++ * 3 + 2] = of;
    }

    void op(int op) {
      if (op == 0xa7 || op >= 0xaa && op <= 0xb1 || op == 0xbf) event(length, STOP, 0);
      u1(op);
      push(EFFECT[op]);
    }

    void local(int op, int index) {
      event(length, op < 0x36 ? LOAD : STORE, index);
      if (index > 255) { u1(0xc4); u1(op); u2(index); }
      else { u1(op); u1(index); }
      push(EFFECT[op]);
    }

    void increment(int index, int by) {
      if (index > 255 || by > 127) { u1(0xc4); u1(0x84); u2(index); u2(by); }
      else { u1(0x84); u1(index); u1(by); }
    }

    void constant(int v) {
      if (v >= -1 && v <= 5) op(3 + v);
      else if (v == (byte) v) { op(0x10); u1(v); }
      else if (v == (short) v) { op(0x11); u2(v); }
      else {
        int index = integer(v);
        if (index < 256) { op(0x12); u1(index); }
        else { op(0x13); u2(index); }
      }
    }

    void constant(long v) {
      if (v == 0 || v == 1) op((int) (9 + v));
      else if (v == (int) v) { constant((int) v); op(0x85); }
      else { op(0x14); u2(wide(v)); }
    }

    void constant(float v) {
      if (Float.floatToRawIntBits(v) == 0 || v == 1 || v == 2) { op(0x0b + (int) v); return; }
      int index = real(v);
      if (index < 256) { op(0x12); u1(index); }
      else { op(0x13); u2(index); }
    }

    /** A class literal. */
    void literal(String internal) {
      op(0x13);
      u2(ClassBytes.this.type(internal));
    }

    void type(int op, String internal) {
      op(op);
      u2(ClassBytes.this.type(internal));
    }

    void field(int op, String owner, String name, String desc) {
      u1(op);
      u2(member(true, owner, name, desc));
      int size = desc.equals("J") || desc.equals("D") ? 2 : 1;
      push(switch (op) { case 0xb2 -> size; case 0xb3 -> -size; case 0xb4 -> size - 1; default -> -size - 1; });
    }

    void invoke(int op, String owner, String name, String desc) {
      u1(op);
      u2(member(false, owner, name, desc));
      pass(op == 0xb8 ? 0 : 1, desc);
    }

    /** A method an interface declares. */
    void interfaceCall(boolean isStatic, String owner, String name, String desc) {
      u1(isStatic ? 0xb8 : 0xb9);
      u2(interfaceMethod(owner, name, desc));
      int words = pass(isStatic ? 0 : 1, desc);
      if (!isStatic) { u1(words); u1(0); }
    }

    /** The effect of a call on the stack. Returns the argument words, starting from {@code words}. */
    private int pass(int words, String desc) {
      int i = 1;
      while (desc.charAt(i) != ')') {
        char k = desc.charAt(i);
        words += k == 'J' || k == 'D' ? 2 : 1;
        while (desc.charAt(i) == '[') i++;
        i = desc.charAt(i) == 'L' ? desc.indexOf(';', i) + 1 : i + 1;
      }
      char ret = desc.charAt(i + 1);
      push(-words);
      push(ret == 'V' ? 0 : ret == 'J' || ret == 'D' ? 2 : 1);
      return words;
    }

    void jump(int op, Label to) {
      event(length, JUMP, fixes.size());
      fixes.add(new Fix(length + 1, length, to, false));
      op(op);
      u2(0);
    }

    /** A 32-bit offset of a switch which started at {@code from}. */
    void target(int from, Label to) {
      event(length, JUMP, fixes.size());
      fixes.add(new Fix(length, from, to, true));
      u4(0);
    }

    /** Binds a label that code can jump to. */
    void bind(Label label) {
      place(label);
      frames.add(label);
      stack = 0;
    }

    /** Binds the start of an exception handler: the exception is on the stack. */
    void handler(Label label) {
      place(label);
      handlers.add(label);
      stack = 1;
      maxStack = Math.max(maxStack, 1);
    }

    /** What a stack trace gives as the line of the code from here on. */
    void line(int number) { lines.add(new int[]{length, number}); }

    /** Marks a position without a frame. */
    void place(Label label) { label.at = length; }

    void range(Label start, Label end, Label handler) {
      if (end.at > start.at) ranges.add(new Range(start, end, handler));
    }

    /** Marks the positions of labels that code can come to, and the edges of what handlers cover. */
    void parts(boolean[] at) {
      for (Label l : frames) at[l.at] = true;
      for (Label l : handlers) at[l.at] = true;
      for (Range r : ranges) at[r.start.at] = at[r.end.at] = true;
    }
    void covered(Covered to) { for (Range r : ranges) to.range(r.start.at, r.end.at, r.handler.at); }
    int target(int jump) { return fixes.get(jump).label.at; }

    /** Leaves nothing to do from one position up to another. */
    void blank(int from, int to) { Arrays.fill(b, from, to, (byte) 0); }
    /** Makes a store only take its value off the stack. */
    void discard(int from, int to, boolean wide) {
      blank(from, to);
      b[from] = (byte) (wide ? 0x58 : 0x57);
    }
    void renumber(int at, boolean wide, int local) {
      if (wide) b[at + 2] = (byte) (local >> 8);
      b[at + (wide ? 3 : 1)] = (byte) local;
    }

    /** Adds another part of the method, written on its own because this one depends on it. Aligned for its switches. */
    void append(Code part) {
      while ((length & 3) != 0) u1(0);
      int by = length;
      for (int i = 0; i < part.length; i++) u1(part.b[i]);
      Set<Label> labels = Collections.newSetFromMap(new IdentityHashMap<>());
      for (Fix f : part.fixes) {
        fixes.add(new Fix(f.at + by, f.from + by, f.label, f.wide));
        labels.add(f.label);
      }
      for (Range r : part.ranges) labels.addAll(List.of(r.start, r.end, r.handler));
      labels.addAll(part.frames);
      labels.addAll(part.handlers);
      for (Label l : labels) l.at += by;
      for (int[] l : part.lines) lines.add(new int[]{l[0] + by, l[1]});
      ranges.addAll(part.ranges);
      frames.addAll(part.frames);
      handlers.addAll(part.handlers);
      maxStack = Math.max(maxStack, part.maxStack);
    }

    private byte[] attribute() {
      if (length > 65535) throw new IllegalStateException("method too large");
      for (Fix f : fixes) {
        if (f.label.at < 0) throw new IllegalStateException("jump to a label without a place");
        int offset = f.label.at - f.from;
        if (f.wide) for (int i = 0; i < 4; i++) b[f.at + i] = (byte) (offset >> 24 - 8 * i);
        else {
          if (offset != (short) offset) throw new IllegalStateException("branch too far");
          b[f.at] = (byte) (offset >> 8);
          b[f.at + 1] = (byte) offset;
        }
      }
      ByteArrayOutputStream bytes = new ByteArrayOutputStream(length + 64);
      boolean mapped = !frames.isEmpty() || !handlers.isEmpty();
      int attribute = mapped ? utf8("StackMapTable") : 0;
      byte[] map = mapped ? stackMap() : null;
      int numbers = lines.isEmpty() ? 0 : utf8("LineNumberTable");
      ClassBytes.write(new DataOutputStream(bytes), o -> {
        o.writeShort(maxStack);
        o.writeShort(locals);
        o.writeInt(length);
        o.write(b, 0, length);
        o.writeShort(ranges.size());
        for (Range r : ranges) {
          o.writeShort(r.start.at);
          o.writeShort(r.end.at);
          o.writeShort(r.handler.at);
          o.writeShort(0);
        }
        o.writeShort((mapped ? 1 : 0) + (numbers == 0 ? 0 : 1));
        if (mapped) {
          o.writeShort(attribute);
          o.writeInt(map.length);
          o.write(map);
        }
        if (numbers != 0) {
          o.writeShort(numbers);
          o.writeInt(2 + lines.size() * 4);
          o.writeShort(lines.size());
          for (int[] l : lines) { o.writeShort(l[0]); o.writeShort(l[1]); }
        }
      });
      return bytes.toByteArray();
    }

    private byte[] stackMap() {
      TreeSet<Integer> at = new TreeSet<>(), caught = new TreeSet<>();
      for (Label l : frames) at.add(l.at);
      for (Label l : handlers) { at.add(l.at); caught.add(l.at); }
      int throwable = handlers.isEmpty() ? 0 : ClassBytes.this.type("java/lang/Throwable");
      ByteArrayOutputStream bytes = new ByteArrayOutputStream();
      ClassBytes.write(new DataOutputStream(bytes), o -> {
        o.writeShort(at.size());
        int last = -1;
        for (int pc : at) {
          int delta = last < 0 ? pc : pc - last - 1;
          boolean handler = caught.contains(pc);
          if (last < 0) {
            o.writeByte(255);
            o.writeShort(delta);
            o.writeShort(frameLocalCount);
            o.write(frameLocals);
            o.writeShort(handler ? 1 : 0);
            if (handler) { o.writeByte(7); o.writeShort(throwable); }
          } else if (handler) {
            o.writeByte(247);
            o.writeShort(delta);
            o.writeByte(7);
            o.writeShort(throwable);
          } else if (delta < 64) o.writeByte(delta);
          else { o.writeByte(251); o.writeShort(delta); }
          last = pc;
        }
      });
      return bytes.toByteArray();
    }
  }

  // Net effect of each opcode used here on the operand stack. Calls and field accesses are worked out above.
  private static final byte[] EFFECT = new byte[256];
  private static void effect(int by, int... ops) { for (int op : ops) EFFECT[op] = (byte) by; }
  static {
    for (int op = 1; op <= 8; op++) EFFECT[op] = 1;
    effect(1, 0x0b, 0x0c, 0x0d, 0x10, 0x11, 0x12, 0x13, 0x15, 0x17, 0x19, 0x59, 0xbb, 0x85, 0x87, 0x8c, 0x8d);
    effect(2, 0x09, 0x0a, 0x14, 0x16, 0x18, 0x5c);
    effect(-1, 0x36, 0x38, 0x3a, 0x57, 0x2e, 0x30, 0x32, 0x33, 0x34, 0x35, 0x88, 0x89, 0x8e, 0x90,
        0x60, 0x62, 0x64, 0x66, 0x68, 0x6a, 0x6c, 0x6e, 0x70, 0x72, 0x78, 0x79, 0x7a, 0x7b, 0x7c, 0x7d, 0x7e, 0x80, 0x82,
        0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0xaa, 0xab, 0xac, 0xae, 0xb0, 0xbf, 0xc6, 0xc7, 0x95, 0x96);
    effect(-2, 0x37, 0x39, 0x58, 0x61, 0x63, 0x65, 0x67, 0x69, 0x6b, 0x6d, 0x6f, 0x71, 0x73, 0x7f, 0x81, 0x83,
        0x9f, 0xa0, 0xa1, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xad, 0xaf);
    effect(-3, 0x4f, 0x51, 0x53, 0x54, 0x55, 0x56, 0x94, 0x97, 0x98);
    effect(-4, 0x50, 0x52);
  }
}
