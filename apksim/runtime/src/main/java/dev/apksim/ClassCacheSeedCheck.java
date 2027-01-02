package dev.apksim;

import java.util.Map;

/**
 * The real ClassCache's use of a maestro run's seed (-Dapksim.maestroClasses, -Dapksim.maestroSeed), one JVM per mode, run by
 * scripts/check-class-cache-hints.sh:
 * "stop": translates one class in a run's folder, prints READY and waits for a SIGTERM, which must save it;
 * "make": translates one class into the folder it is given (no seed) and saves it;
 * "look": reads a class from the seed (owners), then translates another one and saves it into the run's own folder.
 * Printed: "HIT owners" for the read, "SAVED" once the flush ends. The seed must come out of "look" unchanged, with its
 * files' times: a read is no write (Pack.open touches a pack only in its own folder).
 */
public final class ClassCacheSeedCheck {
    static final String[] KEYS = {"rtcheck"};

    public static void main(String[] args) throws InterruptedException {
        if (args[0].equals("stop")) {
            // A maestro run's stop: a translated class, then SIGTERM after READY (the script sends it); the shutdown hook saves.
            ClassCache cache = ClassCache.open(KEYS, "check.pkg");
            cache.put(0, "Lcheck/E;", new byte[] {7, 8, 9}, Map.of("Lcheck/F;", (byte) 1), () -> null);
            System.out.println("READY");
            System.out.flush();
            Thread.sleep(60_000);
            System.exit(1);  // not reached: SIGTERM ends the JVM first
        } else if (args[0].equals("make")) {
            ClassCache cache = ClassCache.open(KEYS, "check.pkg");
            cache.put(0, "Lcheck/A;", new byte[] {1, 2, 3}, Map.of("Lcheck/B;", (byte) 1), () -> null);
            ClassCache.flush();
            System.out.println("SAVED");
        } else {
            ClassCache cache = ClassCache.open(KEYS, "check.pkg");
            String[] owners = cache.owners(0, "Lcheck/A;");
            System.out.println("HIT " + (owners == null ? "none" : String.join(",", owners)));
            cache.put(0, "Lcheck/C;", new byte[] {4, 5, 6}, Map.of("Lcheck/D;", (byte) 1), () -> null);
            ClassCache.flush();
            System.out.println("SAVED");
        }
        System.exit(0);
    }
}
