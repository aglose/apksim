package dev.apksim.dex;

import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.AnnotationNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.IincInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.VarInsnNode;

/**
 * Translates .dex fixtures with apksim's translator, loads each into a plain JVM and runs its
 * {@code fixture.Checks.run()} (scripts/check-translator.sh, CI). The fixtures (testapks/translator-fixture) are the
 * same Java built with R8 and with D8 in debug mode, in shapes the translator once miscompiled: they need the
 * compilers' register reuse across ints, floats and objects, which ordinary test code rarely gets. Needs no Android
 * framework: the fixture supplies its own clock.
 */
public final class TranslatorCheck {
  private TranslatorCheck() {}

  public static void main(String[] args) throws Exception {
    boolean failed = false;
    for (String path : args) {
      Path file = Path.of(path);
      // What an app may do to a final field follows its targetSdk (fixture.FinalFields): once below the change, once at it.
      for (int target : Files.isDirectory(file) ? new int[] {36} : new int[] {36, 37}) {
        dev.apksim.CompatTable.configure("fixture", target);
        System.setProperty("fixture.target", Integer.toString(target));
        failed |= !check(file);
      }
    }
    if (failed) System.exit(1);
  }

  private static boolean check(Path path) throws Exception {
    if (Files.isDirectory(path)) return checkMulti(path);
    DexFile dex = new DexFile(ByteBuffer.wrap(Files.readAllBytes(path)));
    Map<String, Integer> index = new HashMap<>();
    for (int i = 0; i < dex.classDefsSize; i++) index.put(internal(dex.className(i)), i);
    ClassLoader parent = TranslatorCheck.class.getClassLoader();
    var loader = new ClassLoader(parent) {
      @Override
      protected Class<?> findClass(String name) throws ClassNotFoundException {
        Integer at = index.get(name.replace('.', '/'));
        if (at == null) throw new ClassNotFoundException(name);
        byte[] b = new ClassTranslator(dex, at, owner -> isInterface(dex, index, parent, owner)).translate();
        return defineClass(name, b, 0, b.length);
      }
    };
    // Define the fixture clock before parent delegation can pick up the instrumented framework jar.
    if (index.containsKey("android/os/SystemClock")) loader.findClass("android.os.SystemClock");
    String failures = (String) loader.loadClass("fixture.Checks").getMethod("run").invoke(null);
    Map<String, AdviceSeen> seenAdvice = new HashMap<>();
    for (Map.Entry<String, Integer> e : index.entrySet()) {
      byte[] b = new ClassTranslator(dex, e.getValue(), owner -> isInterface(dex, index, parent, owner)).translate();
      failures += adviceParameters(b, seenAdvice);
    }
    if (index.containsKey("net/bytebuddy/asm/Advice")) {
      failures += expectedAdviceFixture(seenAdvice);
    }
    if (!failures.isEmpty()) {
      System.err.print("translator check failed: " + path.getFileName() + "\n" + failures);
      return false;
    }
    if (Coverage.ON) collectInside(loader);
    System.out.println("translator check passed: " + path.getFileName() + " (" + index.size() + " classes" + (Coverage.ON ? ", covered)" : ")"));
    return true;
  }

  /**
   * A GC while a covered method is interpreted whose handler reads its lock, with a line in the try where the lock's
   * register holds an int (Shapes.unregister, D8's debug build): the counter there once ended the JVM
   * (MethodTranslator.misleadsHandler).
   */
  private static void collectInside(ClassLoader loader) throws Exception {
    var method = loader.loadClass("fixture.Shapes").getDeclaredMethod("unregister", java.util.List.class, Object.class);
    method.setAccessible(true);
    // One of the two is called, whichever way the method goes.
    var log = new java.util.ArrayList<Object>() {
      @Override
      public boolean add(Object line) {
        System.gc();
        return super.add(line);
      }
    };
    Object callback = new Object() {
      @Override
      public int hashCode() {
        System.gc();
        return 1;
      }
    };
    method.invoke(null, log, callback);
    if (!Coverage.counters().containsKey("fixture.Shapes")) throw new IllegalStateException("fixture.Shapes was not covered");
  }

  /**
   * A folder of classes.dex, classes2.dex...: one app over several DEX files, as R8 writes it, each class translated
   * with the whole app's hierarchy (as AppClasses does); fixture.MultiImpl.run() and fixture.MultiTimers.run() check.
   */
  private static boolean checkMulti(Path dir) throws Exception {
    java.util.List<Path> files;
    try (var st = Files.list(dir)) {
      files = st.filter(f -> f.toString().endsWith(".dex")).sorted().toList();
    }
    java.util.List<DexFile> dexes = new java.util.ArrayList<>();
    Map<String, int[]> index = new HashMap<>();
    for (Path f : files) {
      DexFile d = new DexFile(ByteBuffer.wrap(Files.readAllBytes(f)));
      for (int i = 0; i < d.classDefsSize; i++) index.putIfAbsent(internal(d.className(i)), new int[] {dexes.size(), i});
      dexes.add(d);
    }
    ClassLoader parent = TranslatorCheck.class.getClassLoader();
    Hierarchy all = (cls, name, desc) -> {
      int[] at = index.get(cls);
      return at == null ? null : Hierarchy.Shape.of(dexes.get(at[0]), at[1], name, desc);
    };
    var loader = new ClassLoader(parent) {
      @Override
      protected Class<?> findClass(String name) throws ClassNotFoundException {
        int[] at = index.get(name.replace('.', '/'));
        if (at == null) throw new ClassNotFoundException(name);
        DexFile d = dexes.get(at[0]);
        byte[] b = new ClassTranslator(d, at[1], owner -> {
          int[] o = index.get(owner);
          if (o != null) return (dexes.get(o[0]).classAccess(o[1]) & Opcodes.ACC_INTERFACE) != 0;
          try {
            return Class.forName(owner.replace('/', '.'), false, parent).isInterface();
          } catch (ClassNotFoundException | LinkageError e) {
            return false;
          }
        }, all).translate();
        return defineClass(name, b, 0, b.length);
      }
    };
    // The fixture's own clock, before the parent's framework jar can answer for it, as in check().
    if (index.containsKey("android/os/SystemClock")) loader.findClass("android.os.SystemClock");
    String failures = (String) loader.loadClass("fixture.MultiImpl").getMethod("run").invoke(null);
    // On its own: the timer reads the fixture's clock only once translated (art-check.py interprets MultiImpl as it is).
    if (index.containsKey("fixture/MultiTimers")) failures += loader.loadClass("fixture.MultiTimers").getMethod("run").invoke(null);
    if (!failures.isEmpty()) {
      System.err.print("translator check failed: " + dir.getFileName() + "\n" + failures);
      return false;
    }
    System.out.println("translator check passed: " + dir.getFileName() + " (" + index.size() + " classes in " + dexes.size() + " DEX files)");
    return true;
  }

  private static final String ON_ENTER = "Lnet/bytebuddy/asm/Advice$OnMethodEnter;";
  private static final String ON_EXIT = "Lnet/bytebuddy/asm/Advice$OnMethodExit;";

  private record AdviceSeen(Set<String> annotations, boolean[] writable, Set<Integer> storedSlots) {}

  /**
   * Byte Buddy inlines an advice method's code and maps its parameter slots onto the advised method's, so a parameter
   * the advice writes (an exit advice's {@code returned = callable.call()}) must be stored in its own slot, never in a
   * copy made at entry ({@code xload param; xstore local}): the advised method's return value would stay as it was.
   * A read-only parameter's slot must never be stored to, whatever the DEX register is reused for: Byte Buddy throws
   * "Cannot write to constant value" for one bound to a constant.
   */
  static String adviceParameters(byte[] translated, Map<String, AdviceSeen> seen) {
    ClassNode c = new ClassNode();
    new ClassReader(translated).accept(c, ClassReader.SKIP_FRAMES);
    StringBuilder out = new StringBuilder();
    for (MethodNode m : c.methods) {
      if (m.instructions.size() == 0) continue;
      Set<String> annots = adviceAnnotations(m);
      if (annots.isEmpty()) continue;
      int params = (Type.getArgumentsAndReturnSizes(m.desc) >> 2) - ((m.access & Opcodes.ACC_STATIC) != 0 ? 1 : 0);
      boolean[] writable = writableSlots(m, params);
      Set<Integer> storedSlots = new HashSet<>();
      AbstractInsnNode prev = null;
      for (AbstractInsnNode i = m.instructions.getFirst(); i != null; i = i.getNext()) {
        if (i.getOpcode() < 0) continue;
        int stored = i instanceof IincInsnNode inc ? inc.var
            : i instanceof VarInsnNode v && v.getOpcode() >= Opcodes.ISTORE && v.getOpcode() <= Opcodes.ASTORE ? v.var : params;
        if (stored < params) {
          storedSlots.add(stored);
          if (!writable[stored]) {
            out.append(c.name).append('.').append(m.name).append(m.desc).append(": store to read-only parameter slot ")
                .append(stored).append(" (Byte Buddy refuses it)\n");
          }
        }
        if (prev instanceof VarInsnNode load && i instanceof VarInsnNode store
            && load.getOpcode() >= Opcodes.ILOAD && load.getOpcode() <= Opcodes.ALOAD
            && store.getOpcode() == load.getOpcode() + (Opcodes.ISTORE - Opcodes.ILOAD)
            && load.var < params && store.var >= params && writable[load.var]) {
          out.append(c.name).append('.').append(m.name).append(m.desc).append(": parameter slot ").append(load.var)
              .append(" copied to local ").append(store.var).append(" (an advice's writes to it would be lost)\n");
        }
        prev = i;
      }
      if (seen != null) seen.put(c.name + "." + m.name + m.desc, new AdviceSeen(annots, writable, storedSlots));
    }
    return out.toString();
  }

  /**
   * Positive checks for {@code advice.dex}: named Byte Buddy advice annotations must survive translation (suppressing
   * them would let {@link #adviceParameters} inspect zero methods), and written advice parameters — notably void
   * {@code Checks.exit}'s slot 0, which {@code Checks.run()} cannot observe — must be stored in their own slots.
   */
  private static String expectedAdviceFixture(Map<String, AdviceSeen> seen) {
    StringBuilder out = new StringBuilder();
    requireAdvice(out, seen, "fixture/Checks.exit(Ljava/lang/Object;Ljava/util/concurrent/Callable;)V", ON_EXIT, 0);
    requireAdvice(out, seen, "fixture/Checks.enter(IJLjava/lang/Object;D)J", ON_ENTER, 0, 1, 3, 4);
    requireAdvice(out, seen, "fixture/Checks.enterLocal(Ljava/lang/Object;Ljava/lang/Object;)V", ON_ENTER, 1);
    requireAdvice(out, seen, "fixture/Checks.exitOn(Ljava/lang/Object;Ljava/util/concurrent/Callable;)Ljava/lang/Object;", ON_EXIT, 1);
    requireAdvice(out, seen, "fixture/Reuse.enter(Ljava/lang/String;Ljava/lang/Object;[Ljava/lang/Object;)Ljava/util/concurrent/Callable;", ON_ENTER);
    requireAdvice(out, seen, "fixture/Reuse.enterPlain(ILjava/lang/String;Ljava/lang/Object;)I", ON_ENTER);
    return out.toString();
  }

  private static void requireAdvice(StringBuilder out, Map<String, AdviceSeen> seen, String method, String annotation, int... expectedStores) {
    AdviceSeen got = seen.get(method);
    if (got == null || !got.annotations().contains(annotation)) {
      out.append(method).append(": missing visible advice annotation ").append(annotation).append('\n');
      return;
    }
    for (int slot : expectedStores) {
      if (slot >= got.writable().length || !got.writable()[slot]) {
        out.append(method).append(": parameter slot ").append(slot).append(" is not marked writable\n");
      }
      if (!got.storedSlots().contains(slot)) {
        out.append(method).append(": missing store to writable parameter slot ").append(slot).append('\n');
      }
    }
  }

  /** Which of an advice method's first {@code params} local slots hold a parameter Byte Buddy lets it write. */
  private static boolean[] writableSlots(MethodNode m, int params) {
    boolean[] writable = new boolean[params];
    int slot = (m.access & Opcodes.ACC_STATIC) != 0 ? 0 : 1;
    Type[] types = Type.getArgumentTypes(m.desc);
    for (int p = 0; p < types.length; p++) {
      var annotations = m.visibleParameterAnnotations == null ? null : m.visibleParameterAnnotations[p];
      for (AnnotationNode a : annotations == null ? java.util.List.<AnnotationNode>of() : annotations) {
        int at = a.values == null ? -1 : a.values.indexOf("readOnly");
        if (a.desc.endsWith("/asm/Advice$Local;") || at >= 0 && Boolean.FALSE.equals(a.values.get(at + 1))) writable[slot] = true;
      }
      slot += types[p].getSize();
    }
    return writable;
  }

  private static Set<String> adviceAnnotations(MethodNode m) {
    if (m.visibleAnnotations == null) return Set.of();
    Set<String> found = null;
    for (AnnotationNode a : m.visibleAnnotations) {
      if (a.desc.endsWith("/asm/Advice$OnMethodEnter;") || a.desc.endsWith("/asm/Advice$OnMethodExit;")) {
        if (found == null) found = new HashSet<>();
        found.add(a.desc);
      }
    }
    return found == null ? Set.of() : found;
  }

  private static boolean isInterface(DexFile dex, Map<String, Integer> index, ClassLoader parent, String owner) {
    Integer at = index.get(owner);
    if (at != null) return (dex.classAccess(at) & Opcodes.ACC_INTERFACE) != 0;
    try {
      return Class.forName(owner.replace('/', '.'), false, parent).isInterface();
    } catch (ClassNotFoundException | LinkageError e) {
      return false;
    }
  }

  /** "Lfixture/Checks;" -> "fixture/Checks". */
  private static String internal(String descriptor) {
    return descriptor.substring(1, descriptor.length() - 1);
  }
}
