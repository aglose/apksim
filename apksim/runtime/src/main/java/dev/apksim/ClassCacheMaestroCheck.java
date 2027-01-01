package dev.apksim;

import java.lang.reflect.Field;
import java.nio.file.Path;

/**
 * Where ClassCache.open puts translated classes in this process: the folder it writes and the seed it only reads, printed
 * as two paths ("-" for none). A maestro run gives both (-Dapksim.maestroClasses, -Dapksim.maestroSeed); an ordinary run
 * writes cacheRoot/classes and reads no seed. Run by scripts/check-class-cache-hints.sh, one process per case, so a
 * check of the real ClassCache, not of the launcher's copy of its rules.
 */
public final class ClassCacheMaestroCheck {
    public static void main(String[] args) throws Exception {
        ClassCache cache = ClassCache.open(new String[0], "check.pkg");
        if (cache == null) {
            System.out.println("off");
            return;
        }
        Path dir = (Path) field(cache, "dir");
        Path seed = (Path) field(cache, "seed");
        // Each runtime key is a folder of its own under the root: the root is what the launcher and the check name.
        System.out.println(dir.getParent() + " " + (seed == null ? "-" : seed.getParent().toString()));
        System.exit(0);
    }

    private static Object field(Object o, String name) throws ReflectiveOperationException {
        Field f = o.getClass().getDeclaredField(name);
        f.setAccessible(true);
        return f.get(o);
    }
}
