package dev.apksim.art;

import java.nio.file.Files;
import java.nio.file.Path;

/** The native half of HeapPages: an old library, or a heap it cannot read, would only show as 15 MB more in every app. */
public final class HeapPagesTest {
  public static void main(String[] args) throws Exception {
    Path jar = Path.of(HeapPages.class.getProtectionDomain().getCodeSource().getLocation().toURI());
    boolean expected = System.getProperty("os.name").startsWith("Mac") && Runtime.version().feature() >= 22
        && Files.exists(jar.resolveSibling("runtime").resolve(System.mapLibraryName("heaptrim")));
    if (expected && !HeapPages.ready()) throw new AssertionError("heap pages are not given back: run scripts/build-native.sh");
    // What is alive stays as it is, and the freed pages can be used again.
    int[][] live = new int[200][];
    for (int round = 0; round < 3; round++) {
      for (int i = 0; i < live.length * 40; i++) {
        int[] made = new int[4096];
        java.util.Arrays.fill(made, i);
        if (i % 40 == 0) live[i / 40] = made;
      }
      HeapPages.collect();
      for (int i = 0; i < live.length; i++) for (int v : live[i]) if (v != i * 40) throw new AssertionError("a collection changed the heap");
    }
    System.out.println("heap pages checks passed" + (expected ? "" : " (ordinary collections here)"));
  }
}
