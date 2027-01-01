package dev.apksim.art;

import java.lang.foreign.*;
import java.lang.invoke.MethodHandle;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import static java.lang.foreign.ValueLayout.*;

/** native/artmetal.m through the JDK 22+ foreign function API. */
final class Metal extends Gpu {
  private static final int TEXT = 2048;
  private final MethodHandle compile, allocate, memory, free, submit;
  private final int alignment;
  private final String name;

  /** Where the library is: beside the jar, in work/runtime, unless a property names the file. */
  static Path library() throws java.net.URISyntaxException {
    String named = System.getProperty("apksim.art.metal");
    if (named != null) return Path.of(named);
    Path jar = Path.of(Metal.class.getProtectionDomain().getCodeSource().getLocation().toURI());
    return jar.resolveSibling("runtime").resolve("libartmetal.dylib");
  }

  Metal() throws Exception {
    if (!System.getProperty("os.name").startsWith("Mac") || !System.getProperty("os.arch").equals("aarch64"))
      throw new Failed("only on Apple Silicon Macs");
    if (fails("open")) throw new Failed("refused by apksim.art.gpuFail");
    Path file = library();
    if (!Files.isReadable(file)) throw new Failed("no " + file + " (scripts/build-native.sh makes it)");
    SymbolLookup lib = SymbolLookup.libraryLookup(file, Arena.global());
    MethodHandle open = fn(lib, "open", JAVA_INT, ADDRESS, JAVA_INT);
    compile = fn(lib, "compile", JAVA_INT, ADDRESS, JAVA_INT, JAVA_INT, ADDRESS, JAVA_INT);
    allocate = fn(lib, "alloc", JAVA_INT, JAVA_LONG);
    memory = fn(lib, "memory", ADDRESS, JAVA_INT);
    submit = fn(lib, "submit", JAVA_INT, ADDRESS, JAVA_INT, ADDRESS, ADDRESS, JAVA_INT);
    free = Linker.nativeLinker().downcallHandle(lib.find("am_free").orElseThrow(), FunctionDescriptor.ofVoid(JAVA_INT));
    try (Arena a = Arena.ofConfined()) {
      MemorySegment text = a.allocate(TEXT);
      if ((int) call(open, text, TEXT) != 0) throw new Failed(text.getString(0));
      name = text.getString(0);
      alignment = Math.max(4, (int) call(fn(lib, "alignment", JAVA_INT)) / 4);
    }
  }

  private static MethodHandle fn(SymbolLookup lib, String name, MemoryLayout result, MemoryLayout... args) {
    return Linker.nativeLinker().downcallHandle(lib.find("am_" + name).orElseThrow(), FunctionDescriptor.of(result, args));
  }

  private static Object call(MethodHandle fn, Object... args) {
    try { return fn.invokeWithArguments(args); }
    catch (RuntimeException | Error e) { throw e; }
    catch (Throwable e) { throw new IllegalStateException(e); }
  }

  /** A fault for the tests of the way back to software: open, compile, memory or submit. */
  private static boolean fails(String what) { return what.equals(System.getProperty("apksim.art.gpuFail")); }

  @Override String name() { return name; }
  @Override int alignment() { return alignment; }

  @Override int compile(String source, boolean kernel, boolean fast) {
    if (fails("compile")) throw new Failed("refused by apksim.art.gpuFail");
    try (Arena a = Arena.ofConfined()) {
      MemorySegment text = a.allocate(TEXT);
      int id = (int) call(compile, a.allocateFrom(source), kernel ? 1 : 0, fast ? 1 : 0, text, TEXT);
      if (id < 0) throw new Failed(text.getString(0));
      return id;
    }
  }

  @Override Memory allocate(int words) {
    int id = fails("memory") ? -1 : (int) call(allocate, 4L * words);
    if (id < 0) throw new Failed("no memory for " + words + " pixels");
    MemorySegment at = ((MemorySegment) call(memory, id)).reinterpret(4L * words);
    return new Memory(id, words, at.asByteBuffer().order(ByteOrder.nativeOrder()).asIntBuffer()) {
      @Override java.nio.ByteBuffer bytes() { return at.asByteBuffer(); }
      @Override void free() { call(free, id); }
    };
  }

  @Override double submit(int[] commands, int length) {
    if (fails("submit")) throw new Failed("refused by apksim.art.gpuFail");
    try (Arena a = Arena.ofConfined()) {
      MemorySegment list = a.allocate(4L * length, 4), millis = a.allocate(JAVA_DOUBLE), text = a.allocate(TEXT);
      MemorySegment.copy(commands, 0, list, JAVA_INT, 0, length);
      int result;
      try { result = (int) submit.invokeExact(list, length, millis, text, TEXT); }
      catch (RuntimeException | Error e) { throw e; }
      catch (Throwable e) { throw new IllegalStateException(e); }
      if (result != 0) throw new Failed(text.getString(0));
      return millis.get(JAVA_DOUBLE, 0);
    }
  }
}
