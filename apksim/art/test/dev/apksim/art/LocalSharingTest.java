package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Random;

/** Random methods do the same with their locals shared as without. */
public final class LocalSharingTest {
  private static final int STEPS = 60, FIRST = 6; // this, int, long, Object, and the fuel
  private static final int[] LOAD = {0x15, 0x16, 0x19, 0x19}, STORE = {0x36, 0x37, 0x3a, 0x3a};
  private static final String O = "Ljava/lang/Object;", DESC = "(IJ" + O + ")Ljava/lang/String;";
  private static final int[] KINDS = {0, 1, 2}, WHERE = {1, 2, 4};

  public static int calls;
  /** What the methods call to throw at times, with a result for each value. */
  public static int mix(int a, int b) {
    if ((++calls & 7) == 0) throw new IllegalStateException();
    return a * 31 + b;
  }

  public static final class Loader extends ClassLoader {
    Loader() { super(LocalSharingTest.class.getClassLoader()); }
    Class<?> define(byte[] b) { return defineClass(null, b, 0, b.length); }
  }

  private int groups, slots, removed;

  private byte[] make(long seed, boolean share) {
    Random random = new Random(seed);
    // Some with more than one word of locals in a set, some with numbers above 255, which take longer instructions.
    int SLOTS = seed % 10 == 0 ? 300 : seed % 10 == 1 ? 90 : 24;
    ClassBytes file = new ClassBytes("dev/apksim/art/Shared", "java/lang/Object", ClassBytes.PUBLIC | ClassBytes.SUPER);
    ClassBytes.Code body = file.new Code(0);
    int[] kinds = new int[SLOTS], at = new int[SLOTS], home = new int[SLOTS];
    int[] last = {0, 1, 2};
    int next = FIRST;
    for (int i = 0; i < SLOTS; i++) {
      kinds[i] = i < 3 ? KINDS[i] : random.nextInt(3);
      home[i] = i < 3 ? i : -1;
      at[i] = next;
      next += kinds[i] == 1 ? 2 : 1;
    }
    String self = "dev/apksim/art/LocalSharingTest";
    ClassBytes.Label[] labels = new ClassBytes.Label[STEPS + 1];
    for (int i = 0; i <= STEPS; i++) labels[i] = new ClassBytes.Label();
    ClassBytes.Label out = new ClassBytes.Label();
    List<ClassBytes.Label[]> tries = new ArrayList<>();
    for (int i = 0; i < STEPS; i++) {
      body.bind(labels[i]);
      if (random.nextInt(3) == 0) {
        // Each way back costs fuel, so every method ends.
        body.increment(FIRST - 1, -1);
        body.local(0x15, FIRST - 1);
        body.jump(0x9b, out);
      }
      for (int n = random.nextInt(5); n >= 0; n--) {
        int to = random.nextInt(SLOTS), kind = kinds[to], from = random.nextInt(SLOTS), other = random.nextInt(SLOTS);
        while (kinds[from] != kind) from = random.nextInt(SLOTS);
        while (kinds[other] != 0) other = random.nextInt(SLOTS);
        // Mostly what was just stored, so that values are short-lived.
        if (random.nextInt(8) != 0) { from = last[kind]; other = last[0]; }
        switch (random.nextInt(4)) {
          case 0 -> { if (kind == 0) body.constant(random.nextInt(9)); else if (kind == 1) body.constant((long) random.nextInt(9)); else body.op(1); }
          case 1, 2 -> body.local(LOAD[kind], at[from]);
          default -> {
            body.local(0x15, at[other]);
            body.constant(i);
            body.invoke(0xb8, self, "mix", "(II)I");
            if (kind == 1) body.op(0x85);
            if (kind == 2) body.invoke(0xb8, "java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;");
          }
        }
        body.local(STORE[kind], at[to]);
        last[kind] = to;
      }
      int where = random.nextInt(9), target = random.nextInt(STEPS);
      if (target <= i && where < 3) { body.increment(FIRST - 1, -1); body.local(0x15, FIRST - 1); body.jump(0x9b, out); body.bind(new ClassBytes.Label()); }
      if (where < 2) {
        int test = random.nextInt(SLOTS);
        while (kinds[test] == 1) test = random.nextInt(SLOTS);
        body.local(LOAD[kinds[test]], at[test]);
        body.jump(kinds[test] == 0 ? 0x99 : 0xc6, labels[target]);
      } else if (where == 2) body.jump(0xa7, labels[target]);
      else if (where == 8) {
        int test = random.nextInt(SLOTS), far = random.nextInt(STEPS - i) + i + 1; // forward, so it costs no fuel
        while (kinds[test] != 0) test = random.nextInt(SLOTS);
        body.local(0x15, at[test]);
        int from = body.length;
        body.op(0xaa);
        while ((body.length & 3) != 0) body.u1(0);
        body.target(from, labels[i + 1]);
        body.u4(0);
        body.u4(2);
        for (int c = 0; c < 3; c++) body.target(from, labels[c == 1 ? i + 1 : far]);
      }
      else if (where == 3) tries.add(new ClassBytes.Label[]{labels[Math.max(0, i - random.nextInt(6))], labels[i + 1], labels[target]});
    }
    body.bind(labels[STEPS]);
    body.bind(out);
    body.constant(0);
    for (int i = 0; i < SLOTS; i += 1 + random.nextInt(16)) {
      body.local(LOAD[kinds[i]], at[i]);
      body.invoke(0xb8, self, "add", "(I" + (kinds[i] == 0 ? "I" : kinds[i] == 1 ? "J" : O) + ")I");
    }
    body.invoke(0xb8, "java/lang/String", "valueOf", "(I)Ljava/lang/String;");
    body.op(0xb0);
    for (ClassBytes.Label[] t : tries) {
      ClassBytes.Label handler = new ClassBytes.Label();
      body.handler(handler);
      body.op(0x57);
      body.increment(FIRST - 1, -1);
      body.local(0x15, FIRST - 1);
      body.jump(0x9b, out);
      body.jump(0xa7, t[2]);
      body.range(t[0], t[1], handler);
    }

    int[] locals = at.clone();
    int count = SLOTS;
    int[] first = new int[SLOTS]; // by local: the register whose value it starts with
    Arrays.setAll(first, i -> i);
    int[] types = kinds;
    if (share) {
      int[] nodes = new int[next];
      Arrays.fill(nodes, -1);
      for (int i = 0; i < SLOTS; i++) nodes[at[i]] = i;
      LocalSharing sharing = new LocalSharing(body, nodes, kinds, KINDS, home);
      count = sharing.groups;
      types = sharing.groupKinds;
      locals = new int[count];
      first = new int[count];
      Arrays.fill(first, -1);
      for (int i = 0; i < SLOTS; i++) if (sharing.entry[i]) {
        if (first[sharing.group[i]] >= 0) throw new AssertionError("two values from the start in one local");
        first[sharing.group[i]] = i;
      }
      next = FIRST;
      for (int g = 0; g < 3; g++) locals[g] = WHERE[g];
      // As JitMethod gives them out.
      for (int i = 0; i < SLOTS; i++) {
        int g = sharing.group[i];
        if (g < 0) { removed++; continue; }
        if (locals[g] != 0) continue;
        if (next > at[i]) throw new AssertionError("a local with a higher number than before");
        locals[g] = next;
        next += kinds[i] == 1 ? 2 : 1;
      }
      sharing.renumber(locals);
      groups += count;
      slots += SLOTS;
    }
    ClassBytes.Code code = file.new Code(next);
    ByteArrayOutputStream frame = new ByteArrayOutputStream();
    int object = file.type("java/lang/Object");
    byte[] ref = {7, (byte) (object >> 8), (byte) object};
    frame.writeBytes(ref);
    frame.write(1);
    frame.write(4);
    frame.writeBytes(ref);
    frame.write(1);
    code.constant(500);
    code.local(0x36, FIRST - 1);
    int[] order = new int[next];
    Arrays.fill(order, -1);
    for (int i = 0; i < count; i++) if (locals[i] >= FIRST) order[locals[i]] = i;
    int entries = 5;
    for (int i : order) if (i >= 0) {
      // Each register starts with a value of its own, as where compiled code takes over a running loop.
      if (!share && i < 3) code.local(LOAD[types[i]], WHERE[i]);
      else if (types[i] == 0) code.constant(first[i] * 7);
      else if (types[i] == 1) code.constant(first[i] * 7L);
      else if (first[i] < 0) code.op(1);
      else {
        code.constant(first[i] * 7);
        code.invoke(0xb8, "java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;");
      }
      code.local(STORE[types[i]], locals[i]);
      if (types[i] == 2) frame.writeBytes(ref); else frame.write(types[i] == 0 ? 1 : 4);
      entries++;
    }
    code.frameLocals(frame.toByteArray(), entries);
    code.append(body);
    file.constructor();
    file.method(ClassBytes.PUBLIC, "run", DESC, code);
    return file.finish();
  }

  public static int add(int sum, int v) { return sum * 31 + v; }
  public static int add(int sum, long v) { return sum * 31 + (int) v; }
  public static int add(int sum, Object v) { return sum * 31 + (v == null ? 0 : v.hashCode()); }

  private static String run(byte[] file, int argument) throws Exception {
    var constructor = new Loader().define(file).getDeclaredConstructor();
    constructor.setAccessible(true);
    Object made = constructor.newInstance();
    calls = 0;
    var method = made.getClass().getMethod("run", int.class, long.class, Object.class);
    try { return method.invoke(made, argument, argument * 5L, argument == 0 ? null : "x" + argument) + " after " + calls; }
    catch (java.lang.reflect.InvocationTargetException e) { return e.getCause().getClass().getName() + " after " + calls; }
  }

  public static void main(String[] args) throws Exception {
    LocalSharingTest t = new LocalSharingTest();
    java.util.Set<String> results = new java.util.HashSet<>();
    for (long seed = 0; seed < 3000; seed++) {
      byte[] plain = t.make(seed, false), shared = t.make(seed, true);
      for (int argument = 0; argument < 2; argument++) {
        String want = run(plain, argument), got = run(shared, argument);
        if (!want.equals(got)) throw new AssertionError("seed " + seed + ": " + got + " instead of " + want);
        results.add(want);
      }
    }
    if (results.size() < 800 || t.groups * 4 > t.slots * 3 || t.removed == 0)
      throw new AssertionError("too little tested: " + results.size() + " results, " + t.groups + " locals for " + t.slots);
    System.out.println("Local sharing checks passed: " + t.slots + " locals became " + t.groups);
  }
}
