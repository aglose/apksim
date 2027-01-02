package dev.apksim.art;

import java.lang.foreign.*;
import java.lang.invoke.MethodHandle;
import java.nio.file.Path;
import java.util.function.LongSupplier;
import static java.lang.foreign.ValueLayout.*;

/** This JVM's working set in MiB, without starting tasklist on every stats request. */
final class WindowsStats implements LongSupplier {
  // PROCESS_MEMORY_COUNTERS on Win64: two DWORDs, then eight SIZE_Ts. WorkingSetSize follows the peak.
  private static final int SIZE = 72, WORKING_SET = 16;
  private final MemorySegment process;
  private final MethodHandle memoryInfo;

  WindowsStats() throws Throwable {
    if (ADDRESS.byteSize() != 8) throw new UnsupportedOperationException("Win64 only");
    SymbolLookup kernel = SymbolLookup.libraryLookup(
        Path.of(System.getenv("SystemRoot"), "System32", "kernel32.dll"), Arena.global());
    Linker linker = Linker.nativeLinker();
    // GetCurrentProcess returns a pseudo-handle. It needs no CloseHandle.
    process = (MemorySegment) linker.downcallHandle(kernel.find("GetCurrentProcess").orElseThrow(),
        FunctionDescriptor.of(ADDRESS)).invokeExact();
    memoryInfo = linker.downcallHandle(kernel.find("K32GetProcessMemoryInfo").orElseThrow(),
        FunctionDescriptor.of(JAVA_INT, ADDRESS, ADDRESS, JAVA_INT));
  }

  @Override public long getAsLong() {
    try (Arena arena = Arena.ofConfined()) {
      MemorySegment counters = arena.allocate(SIZE, 8);
      if ((int) memoryInfo.invokeExact(process, counters, SIZE) == 0) return -1;
      return counters.get(JAVA_LONG, WORKING_SET) >> 20;
    } catch (Throwable e) {
      if (e instanceof Error error && !(error instanceof LinkageError)) throw error;
      return -1; // Let Stats try the system helpers.
    }
  }
}
