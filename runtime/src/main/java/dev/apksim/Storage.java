package dev.apksim;

import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.channels.FileChannel;
import java.nio.channels.FileLock;
import java.nio.file.Files;
import java.nio.file.FileVisitResult;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.StandardOpenOption;
import java.util.Comparator;
import java.util.List;
import java.util.stream.Stream;

/**
 * Where an instance keeps its files. App data survives restarts, like on a device; the first running
 * instance of an app gets its normal data, and further concurrent instances get their own. Everything
 * else is scratch, removed on exit and swept on the next launch if a process was killed.
 */
final class Storage {
  private static FileLock held; // Kept for the life of the process.
  private static volatile String heldSlot;

  /** The name of the data slot this process holds (default, instance-1, serve-0...), or null before one is taken. */
  static String heldSlot() {
    return heldSlot;
  }
  private static Path scratch;

  private Storage() {}

  /** This process's scratch folder (work/tmp/PID), swept on a later launch once the process is gone. */
  static Path scratch() {
    return scratch != null ? scratch : Path.of(System.getProperty("java.io.tmpdir"));
  }

  /** The launcher points java.io.tmpdir at work/tmp/PID, since the JDK reads it only at startup. */
  static void initScratch() throws IOException {
    if (scratch != null) return;  // a standby did it before it waited
    scratch = Path.of(System.getProperty("java.io.tmpdir"));
    // Not a beamed instance's to do: it may not read the others' (BeamSandbox); ordinary launches and the agent sweep.
    if (BeamSandbox.ON) return;
    // Git Bash's PID is unrelated to the Windows JVM. Publish the owner after startup.
    if (HostOs.WINDOWS && scratch.getFileName().toString().startsWith("windows.")) {
      Files.writeString(scratch.resolve(".owner"), Long.toString(ProcessHandle.current().pid()));
    }
    try {
      sweepDeadInstances(scratch.getParent());
    } catch (IOException e) {
      System.err.println("[apksim] could not sweep old scratch folders: " + e);  // the next launch does
    }
  }

  private static void sweepDeadInstances(Path base) throws IOException {
    try (Stream<Path> dirs = Files.list(base)) {
      dirs.forEach(d -> {
        String name = d.getFileName().toString();
        try {
          if (name.startsWith(".sweep-")) {
            // A folder another sweeper claimed: its owner is the last number. Taken over only if that one died.
            long owner = Long.parseLong(name.substring(name.lastIndexOf('-') + 1));
            if (ProcessHandle.of(owner).map(ProcessHandle::isAlive).orElse(false)) return;
            deleteTree(d);
            return;
          }
          if (HostOs.WINDOWS && name.matches("windows[.]([a-zA-Z0-9]{8}|[a-f0-9]{32})")) {
            Path owner = d.resolve(".owner");
            if (!Files.isDirectory(d, LinkOption.NOFOLLOW_LINKS)
                || !Files.isRegularFile(owner, LinkOption.NOFOLLOW_LINKS)) return;
            try {
              name = Files.readString(owner);
            } catch (IOException e) {
              return;
            }
          }
          long pid = Long.parseLong(name);
          if (ProcessHandle.of(pid).map(ProcessHandle::isAlive).orElse(false)) return;
        } catch (NumberFormatException e) {
          return; // Not one of ours.
        }
        // Claim the dead folder by renaming it, so only one sweeper deletes it; losing the race (or any failure) is fine.
        Path claimed = d.resolveSibling(".sweep-" + d.getFileName() + "-" + ProcessHandle.current().pid());
        try {
          Files.move(d, claimed);
        } catch (IOException | RuntimeException e) {
          return;  // gone already, or another sweeper has it
        }
        deleteTree(claimed);
      });
    } catch (UncheckedIOException e) {
      // Same: best effort.
    }
  }

  static void deleteScratch() {
    if (scratch != null) deleteTree(scratch);
  }

  static void deleteTree(Path dir) {
    // Walking does not follow symlinks, so the link to the persistent data dir is removed, not its target. Files that
    // vanish mid-walk (another sweeper, a reaped process finishing its own cleanup) are not errors.
    try {
      Files.walkFileTree(dir, new SimpleFileVisitor<>() {
        @Override
        public FileVisitResult visitFile(Path f, BasicFileAttributes a) {
          try {
            Files.deleteIfExists(f);
          } catch (IOException e) {
            // Best effort: the next launch sweeps it again.
          }
          return FileVisitResult.CONTINUE;
        }

        @Override
        public FileVisitResult visitFileFailed(Path f, IOException e) {
          return FileVisitResult.CONTINUE;
        }

        @Override
        public FileVisitResult postVisitDirectory(Path d, IOException e) {
          try {
            Files.deleteIfExists(d);
          } catch (IOException ex) {
            // Same.
          }
          return FileVisitResult.CONTINUE;
        }
      });
    } catch (IOException | RuntimeException e) {
      // Same.
    }
  }

  /**
   * A path from a command, against the launch's working directory. Not Path.toAbsolutePath: the JDK fixes that at
   * JVM start, and an instance from a standby (Standby) started elsewhere and moved to the launch's directory.
   */
  static Path absolute(String path) {
    return Path.of(System.getProperty("user.dir")).resolve(path);
  }

  /**
   * A suffix for a file written beside its final name and renamed into place. Not the PID alone: processes in separate
   * containers sharing one cache volume (docker run per test) often have the same PID.
   */
  static String tmpTag() {
    return "." + ProcessHandle.current().pid() + "-" + Long.toHexString(java.util.concurrent.ThreadLocalRandom.current().nextLong()) + ".tmp";
  }

  /** Empties a data directory this instance holds (Storage.dataDir), keeping its lock. */
  static void clearDataDir(Path dir) throws IOException {
    // Not deleteTree's best effort: a launch that asked for fresh data must not go on with some of the old.
    List<Path> paths;
    try (Stream<Path> all = Files.walk(dir)) {
      paths = all.filter(p -> !p.equals(dir) && !p.equals(dir.resolve(".lock"))).sorted(Comparator.reverseOrder()).toList();
    }
    for (Path p : paths) Files.delete(p);  // walking does not follow links, so a link is removed, not its target
  }

  static final String TRAINING_SLOTS = "APKSIM_APK_AOT_SLOTS";

  private static Path slotParent(Path root, String pkg, String name) throws IOException {
    Path stage = trainingStage(name);
    return stage == null ? root.resolve("data").resolve(pkg) : stage;
  }

  // ApkAot runs one app per stage, always cold. A restart (exec) inherits the same directory.
  // Accept only the builder's two directory names under STATE/tmp, never an arbitrary path.
  // A missing or linked directory must never fall back to persistent slots or test reports.
  static Path trainingStage(String name) throws FileNotFoundException {
    String stage = System.getenv(TRAINING_SLOTS);
    if (stage == null) return null;
    String state = System.getenv("APKSIM_HOME");
    if (!"apkaot".equals(name) || !"0".equals(System.getenv("APKSIM_STANDBY"))
        || state == null || state.isEmpty() || !stage.matches("apkaot-[0-9]+/slots-[0-9]+")) {
      throw new FileNotFoundException("invalid APK training slot directory");
    }
    Path tmp = Path.of(state, "tmp");
    Path slots = tmp.resolve(stage);
    if (!Files.isDirectory(tmp, LinkOption.NOFOLLOW_LINKS)
        || !Files.isDirectory(slots.getParent(), LinkOption.NOFOLLOW_LINKS)
        || !Files.isDirectory(slots, LinkOption.NOFOLLOW_LINKS)) {
      throw new FileNotFoundException("missing or linked APK training slot directory");
    }
    return slots;
  }

  // Check before even reading a slot's locale. Ordinary launches use instance-1 and up, never instance-0
  // (which an older --data-slots instance launch could have left behind).
  private static String slotError(String name, String kept) {
    if ("instance".equals(name)) return "--data-slots: instance is reserved for ordinary launches";
    if (name != null && !name.matches("[a-z][a-z0-9]{0,15}")) return "bad --data-slots name: " + name;
    if (kept != null) {
      boolean ours = name == null ? kept.matches("default|instance-[1-9][0-9]{0,5}")
          : kept.matches(name + "-(0|[1-9][0-9]{0,5})");
      if (!ours) return "the restarted app's data slot " + kept + " is not one of this launch's";
    }
    return null;
  }

  /**
   * The slot {@link #dataDir} takes for the app, found without taking it: the one a restarted app comes back to, else
   * the first slot no instance holds (one not made yet counts). Its lock is tested and released, never kept. For
   * reading the app's locale before the slot is taken (SimRunner's configuration). Null for a bad --data-slots name.
   */
  static Path peekDataDir(Path root, String pkg) throws IOException {
    String name = System.getProperty("apksim.dataSlots");
    String kept = Restarts.handed("slot");
    if (slotError(name, kept) != null) return null;
    Path parent = slotParent(root, pkg, name);
    if (kept != null) return parent.resolve(kept);
    for (int slot = 0; ; slot++) {
      String slotName = name != null ? name + "-" + slot : slot == 0 ? "default" : "instance-" + slot;
      Path dir = parent.resolve(slotName);
      if (!Files.isDirectory(dir)) return dir;
      try (FileChannel lock = FileChannel.open(dir.resolve(".lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE)) {
        FileLock l = lock.tryLock();
        if (l != null) {
          l.release();
          return dir;
        }
      }
    }
  }

  /**
   * The persistent data directory for this instance: the first free of default, instance-1, ... or, with
   * {@code --data-slots NAME} (apksim serve), of NAME-0, NAME-1, ..., which an ordinary launch never takes, so a
   * served session's --fresh never empties the owner's own data.
   */
  static Path dataDir(Path root, String pkg) throws IOException {
    if (AppProcesses.data() != null) {  // the app's default process holds the slot, for as long as this one runs
      heldSlot = AppProcesses.slot();
      return AppProcesses.data();
    }
    String name = System.getProperty("apksim.dataSlots");
    String kept = Restarts.handed("slot");
    String error = slotError(name, kept);
    if (error != null) throw new IOException(error);
    // An app that restarted its process comes back in the slot it left (Restarts), and in no other: the instance that
    // held it is ending (a session starts the next one as soon as the launcher's client has gone), so it is waited for.
    Path parent = slotParent(root, pkg, name);
    if (kept != null) {
      Path dir = parent.resolve(kept);
      Files.createDirectories(dir);
      for (long until = System.nanoTime() + 10_000_000_000L; ; ) {
        FileChannel lock = FileChannel.open(dir.resolve(".lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE);
        FileLock l = lock.tryLock();
        if (l != null) {
          held = l;
          heldSlot = kept;
          return dir;
        }
        lock.close();
        if (System.nanoTime() > until) throw new IOException("the restarted app's data slot " + kept + " is still held");
        try {
          Thread.sleep(50);
        } catch (InterruptedException e) {
          throw new IOException("interrupted waiting for the data slot " + kept);
        }
      }
    }
    for (int slot = 0; ; slot++) {
      String slotName = name != null ? name + "-" + slot : slot == 0 ? "default" : "instance-" + slot;
      Path dir = parent.resolve(slotName);
      Files.createDirectories(dir);
      FileChannel lock = FileChannel.open(dir.resolve(".lock"), StandardOpenOption.CREATE, StandardOpenOption.WRITE);
      FileLock l = lock.tryLock();
      if (l != null) {
        held = l;
        heldSlot = slotName;
        return dir;
      }
      lock.close();
    }
  }
}
