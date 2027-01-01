package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

/**
 * Writes the one-method classes of {@link ArmEmitter}. The local variables have the same types at every
 * label and the operand stack is empty there, so one full stack map frame and "same" frames after it suffice.
 */
final class ArmAsm {
  static final int ACONST_NULL = 1, ICONST_0 = 3, LCONST_0 = 9, LCONST_1 = 10, BIPUSH = 16, SIPUSH = 17, LDC_W = 19, LDC2_W = 20,
      ILOAD = 21, LLOAD = 22, ALOAD = 25, LALOAD = 47, AALOAD = 50, ISTORE = 54, LSTORE = 55, ASTORE = 58, LASTORE = 80,
      POP = 87, POP2 = 88, DUP = 89, DUP2 = 92, SWAP = 95, IADD = 96, LADD = 97, FADD = 98, DADD = 99, ISUB = 100, LSUB = 101,
      FSUB = 102, DSUB = 103, IMUL = 104, LMUL = 105, FMUL = 106, DMUL = 107, FDIV = 110, DDIV = 111,
      LNEG = 117, FNEG = 118, DNEG = 119, ISHL = 120, LSHL = 121, ISHR = 122, LSHR = 123, IUSHR = 124, LUSHR = 125,
      IAND = 126, LAND = 127, IOR = 128, LOR = 129, IXOR = 130, LXOR = 131, IINC = 132, I2L = 133, I2F = 134,
      I2D = 135, L2I = 136, L2F = 137, L2D = 138, F2I = 139, F2L = 140, F2D = 141, D2I = 142, D2L = 143, D2F = 144,
      I2B = 145, I2S = 147, LCMP = 148, IFEQ = 153, IFNE = 154, IFLT = 155, IFGE = 156, IFGT = 157, IFLE = 158,
      IF_ICMPEQ = 159, IF_ICMPNE = 160, IF_ICMPLT = 161, IF_ICMPGE = 162, IF_ICMPGT = 163, IF_ICMPLE = 164,
      GOTO = 167, LRETURN = 173, ATHROW = 191, GETSTATIC = 178, GETFIELD = 180, PUTFIELD = 181, INVOKEVIRTUAL = 182, INVOKESTATIC = 184;

  private static byte[] grow(byte[] b, int need) { return need <= b.length ? b : Arrays.copyOf(b, Math.max(need, b.length * 2)); }

  private byte[] pool = new byte[2048], code = new byte[8192];
  private int poolSize, poolCount = 1;
  int size;
  private final Map<Object, Integer> constants = new HashMap<>();
  private int[] labels = new int[256];     // bytecode offset, or -1
  private int labelCount;
  private int[] fixAt = new int[256], fixFrom = new int[256], fixLabel = new int[256];
  private int fixes;
  private final java.util.BitSet frames = new java.util.BitSet();
  private boolean oversize;
  private int maxLocals;
  private int guarded, covered = -1;  // where the code begins and ends that an exception handler covers. The handler starts at the end.
  private String caught;
  private int early = -1;

  private void pool1(int v) { pool = grow(pool, poolSize + 1); pool[poolSize++] = (byte) v; }
  private void pool2(int v) { pool1(v >> 8); pool1(v); }
  private void pool4(int v) { pool2(v >>> 16); pool2(v); }

  private int utf8(String text) {
    Integer known = constants.get(text);
    if (known != null) return known;
    byte[] bytes = text.getBytes(StandardCharsets.US_ASCII);
    pool1(1);
    pool2(bytes.length);
    for (byte b : bytes) pool1(b);
    constants.put(text, poolCount);
    return poolCount++;
  }

  private record Ref(int tag, String owner, String name, String type) {}

  int type(String name) {
    Ref key = new Ref(7, name, null, null);
    Integer known = constants.get(key);
    if (known != null) return known;
    int text = utf8(name);
    pool1(7);
    pool2(text);
    constants.put(key, poolCount);
    return poolCount++;
  }

  private int member(int tag, String owner, String name, String type) {
    Ref key = new Ref(tag, owner, name, type);
    Integer known = constants.get(key);
    if (known != null) return known;
    int o = type(owner), n = utf8(name), t = utf8(type);
    pool1(12);
    pool2(n);
    pool2(t);
    int pair = poolCount++;
    pool1(tag);
    pool2(o);
    pool2(pair);
    constants.put(key, poolCount);
    return poolCount++;
  }

  private void u1(int v) { code = grow(code, size + 1); code[size++] = (byte) v; }
  private void u2(int v) { u1(v >> 8); u1(v); }

  void op(int opcode) { u1(opcode); }

  void local(int opcode, int index) {
    maxLocals = Math.max(maxLocals, index + 2);
    int group = opcode == ILOAD ? 26 : opcode == LLOAD ? 30 : opcode == ALOAD ? 42 : opcode == ISTORE ? 59
        : opcode == LSTORE ? 63 : 75;
    if (index < 4) { u1(group + index); return; }
    if (index > 255) { u1(196); u1(opcode); u2(index); return; }
    u1(opcode);
    u1(index);
  }

  void iinc(int index, int by) {
    if (index > 255 || by > 127) { u1(196); u1(IINC); u2(index); u2(by); }
    else { u1(IINC); u1(index); u1(by); }
  }

  void push(int v) {
    if (v >= -1 && v <= 5) u1(ICONST_0 + v);
    else if (v == (byte) v) { u1(BIPUSH); u1(v); }
    else if (v == (short) v) { u1(SIPUSH); u2(v); }
    else {
      Integer known = constants.get(v);
      if (known == null) {
        pool1(3);
        pool4(v);
        constants.put(v, known = poolCount++);
      }
      u1(LDC_W);
      u2(known);
    }
  }

  void push(long v) {
    if (v == 0 || v == 1) { u1(LCONST_0 + (int) v); return; }
    if (v == (short) v) { push((int) v); u1(I2L); return; }
    Integer known = constants.get(v);
    if (known == null) {
      pool1(5);
      pool4((int) (v >>> 32));
      pool4((int) v);
      constants.put(v, known = poolCount);
      poolCount += 2;
    }
    u1(LDC2_W);
    u2(known);
  }

  void field(int opcode, String owner, String name, String type) { u1(opcode); u2(member(9, owner, name, type)); }
  void call(String owner, String name, String type) { u1(INVOKESTATIC); u2(member(10, owner, name, type)); }
  void virtual(String owner, String name, String type) { u1(INVOKEVIRTUAL); u2(member(10, owner, name, type)); }

  int label() {
    if (labelCount == labels.length) labels = Arrays.copyOf(labels, labelCount * 2);
    labels[labelCount] = -1;
    return labelCount++;
  }

  void bind(int label) {
    labels[label] = size;
    frames.set(size);
  }

  void guard() { guarded = size; }

  /** The first label, before the local variables of the frame exist. */
  void early(int label) {
    bind(label);
    early = size;
  }

  /** What follows handles an exception from anywhere since guard(). The exception is on the stack. */
  void handler(String type) {
    covered = size;
    caught = type;
    frames.set(size);
  }

  private void fix(int at, int from, int label) {
    if (fixes == fixAt.length) {
      fixAt = Arrays.copyOf(fixAt, fixes * 2);
      fixFrom = Arrays.copyOf(fixFrom, fixes * 2);
      fixLabel = Arrays.copyOf(fixLabel, fixes * 2);
    }
    fixAt[fixes] = at;
    fixFrom[fixes] = from;
    fixLabel[fixes++] = label;
  }

  void jump(int opcode, int label) {
    int from = size;
    u1(opcode);
    fix(size, from, label);
    u2(0);
  }

  /** A tableswitch over 0 ... targets.length-1. Any other value takes the first target. */
  void table(int[] targets) {
    int from = size;
    u1(170);
    while ((size & 3) != 0) u1(0);
    fix(-size - 1, from, targets[0]);
    u2(0); u2(0);
    u2(0); u2(0);
    u2(0); u2(targets.length - 1);
    for (int t : targets) {
      fix(-size - 1, from, t);
      u2(0); u2(0);
    }
  }

  private static void put2(ByteArrayOutputStream out, int v) { out.write(v >> 8); out.write(v); }
  private static void put4(ByteArrayOutputStream out, int v) { put2(out, v >>> 16); put2(out, v); }

  /** The class, or null if a branch does not fit. {@code locals} lists the verification types: 'I', 'J' or a class name. */
  byte[] finish(String name, String parent, String method, String type, String[] locals) {
    for (int i = 0; i < fixes; i++) {
      int delta = labels[fixLabel[i]] - fixFrom[i], at = fixAt[i];
      if (labels[fixLabel[i]] < 0) throw new IllegalStateException("unbound label");
      if (at < 0) {
        at = -at - 1;
        code[at] = (byte) (delta >> 24);
        code[at + 1] = (byte) (delta >> 16);
        at += 2;
      } else if (delta != (short) delta) return null;
      code[at] = (byte) (delta >> 8);
      code[at + 1] = (byte) delta;
    }
    if (size > 65535) return null;
    ByteArrayOutputStream map = new ByteArrayOutputStream();
    int last = -1, count = 0;
    boolean full = false;
    for (int at = frames.nextSetBit(0); at >= 0 && at < size; at = frames.nextSetBit(at + 1)) {
      int delta = at - last - 1;
      count++;
      if (at == early) { map.write(delta); last = at; continue; } // the parameters only
      if (!full) {
        full = true;
        map.write(255);
        put2(map, delta);
        put2(map, locals.length);
        for (String local : locals) {
          switch (local) {
            case "I" -> map.write(1);
            case "J" -> map.write(4);
            default -> { map.write(7); put2(map, type(local)); }
          }
        }
        put2(map, 0);
      } else if (at == covered) {
        map.write(247); // the same locals and one stack item
        put2(map, delta);
        map.write(7);
        put2(map, type(caught));
      } else if (delta < 64) map.write(delta);
      else { map.write(251); put2(map, delta); }
      last = at;
    }
    int handles = covered < 0 ? 0 : type(caught);
    int self = type(name), base = type(parent);
    int init = member(10, parent, "<init>", "()V");
    int codeName = utf8("Code"), tableName = utf8("StackMapTable");
    int initName = utf8("<init>"), initType = utf8("()V"), methodName = utf8(method), methodType = utf8(type);
    ByteArrayOutputStream out = new ByteArrayOutputStream(poolSize + size + map.size() + 256);
    put4(out, 0xcafebabe);
    put4(out, 61);
    put2(out, poolCount);
    out.write(pool, 0, poolSize);
    put2(out, 0x1030); // final synthetic super
    put2(out, self);
    put2(out, base);
    put4(out, 0);      // no interfaces or fields
    put2(out, 2);
    put2(out, 0);
    put2(out, initName);
    put2(out, initType);
    put2(out, 1);
    put2(out, codeName);
    put4(out, 17);
    put2(out, 1);
    put2(out, 1);
    put4(out, 5);
    out.write(ALOAD + 17); // aload_0
    out.write(183);
    put2(out, init);
    out.write(177);
    put4(out, 0);
    put2(out, 0);      // final
    put2(out, methodName);
    put2(out, methodType);
    put2(out, 1);
    put2(out, codeName);
    put4(out, 12 + size + 8 + map.size() + (covered < 0 ? 0 : 8));
    put2(out, 24);     // operand stack
    put2(out, maxLocals + 2);
    put4(out, size);
    out.write(code, 0, size);
    put2(out, covered < 0 ? 0 : 1);
    if (covered >= 0) {
      put2(out, guarded);
      put2(out, covered);
      put2(out, covered);
      put2(out, handles);
    }
    put2(out, 1);
    put2(out, tableName);
    put4(out, 2 + map.size());
    put2(out, count);
    out.write(map.toByteArray(), 0, map.size());
    put2(out, 0);
    return out.toByteArray();
  }
}
