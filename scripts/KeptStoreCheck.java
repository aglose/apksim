package dev.apksim.serve;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** Runs as an ordinary user so a denied open really fails, even with the containing folder still writable. */
public final class KeptStoreCheck {
  private static final String PKG = "example.app", SHA = "a".repeat(64);
  private static final long NOW = System.currentTimeMillis();
  private static final FileTime OLD = FileTime.fromMillis(NOW - 7_200_000);

  private static void check(boolean ok, String why) {
    if (!ok) throw new AssertionError(why);
  }

  interface Action {
    void run() throws IOException;
  }

  private static void fails(Action action, String why) throws IOException {
    try {
      action.run();
    } catch (IOException expected) {
      return;
    }
    throw new AssertionError(why);
  }

  private static void denied(Path path, Action action) throws IOException {
    var mode = Files.getPosixFilePermissions(path);
    try {
      Files.setPosixFilePermissions(path, Set.of());
      check(!Files.isReadable(path), "run as a user subject to file permissions");
      action.run();
    } finally {
      Files.setPosixFilePermissions(path, mode);
    }
  }

  private static void protectedEntry(KeptStore store, String id, Path replacement) throws IOException {
    fails(() -> store.find(id, PKG), "read failure reported as a new or usable entry");
    store.touch(id, PKG);
    fails(() -> store.save(id, PKG, replacement, SHA, List.of()), "replaced an unreadable entry");
    store.sweep();
  }

  private static Path save(KeptStore store, String id, Path state, Path slot) throws IOException {
    return save(store, id, state, slot, PKG);
  }

  private static Path save(KeptStore store, String id, Path state, Path slot, String pkg) throws IOException {
    Path pack = store.newPack(id, pkg);
    try (var out = Files.newOutputStream(pack)) {
      SlotPack.pack(state, slot, pkg, out);
    }
    store.save(id, pkg, pack, SHA, List.of());
    return pack;
  }

  private static void listing(Path state, Path slot) throws IOException {
    KeptStore store = new KeptStore(state.resolve("listing"), "", 2, 14);
    String id = store.id("mixed");
    save(store, id, state, slot);
    check(store.take(id), "reserve mixed key");
    Map<?, ?> healthy = (Map<?, ?>) Json.parse(store.describe(id));
    check(Boolean.TRUE.equals(healthy.get("inUse")) && healthy.get("packages") instanceof List<?> packages
        && packages.size() == 1 && PKG.equals(((Map<?, ?>) packages.get(0)).get("package")), "healthy listing");
    String other = "example.other";
    Path meta = save(store, id, state, slot, other).resolveSibling("meta.properties");
    denied(meta, () -> check(healthy.equals(Json.parse(store.describe(id))), "one unreadable package hid its healthy sibling"));
    String both = store.describe(id);
    check(both.contains(other) && both.contains(PKG), "package missing after access returned");
  }

  public static void main(String[] args) throws IOException {
    Path state = Files.createTempDirectory(Path.of(args[0]), "state");
    KeptStore store = new KeptStore(state.resolve("kept"), "", 2, 14);
    check(store.claim(), "no sweep lock");
    String id = store.id("first");
    Path slot = Files.createDirectories(state.resolve("app/slot"));
    Path sub = Files.createDirectory(slot.resolve("sub"));
    Files.writeString(sub.resolve("value"), "one");
    Files.createSymbolicLink(slot.resolve("link"), sub);
    listing(state, slot);
    check(store.find(id, PKG) == null, "first use");
    Path old = save(store, id, state, slot);  // no .device
    Path restored = state.resolve("restored");
    SlotPack.unpack(old, restored);
    check(Files.readString(restored.resolve("sub/value")).equals("one") && Files.notExists(restored.resolve("link")), "link followed");
    Files.setLastModifiedTime(old, OLD);
    byte[] original = Files.readAllBytes(old);
    Path meta = old.resolveSibling("meta.properties");
    String good = Files.readString(meta);
    Path next = Files.copy(old, store.newPack(id, PKG));
    denied(meta, () -> protectedEntry(store, id, next));
    check(Files.readString(meta).equals(good) && store.find(id, PKG).zip().equals(old), "failed read changed metadata");
    check(Arrays.equals(original, Files.readAllBytes(old)), "sweep lost retained data");

    for (String bad : List.of("", good + "bad=\\uXXXX\n", good.replace("data=", "other="),
        good.replace("signers=", "other="), good.replace(SHA, "short"), good.replace("saved=", "other="),
        good.replace("used=", "used=bad"), good.replace(old.getFileName().toString(), "data-0000000000000000.zip"))) {
      Files.writeString(meta, bad);
      protectedEntry(store, id, next);
      check(Files.readString(meta).equals(bad) && Arrays.equals(original, Files.readAllBytes(old)), "damaged entry changed");
    }
    Files.writeString(meta, good);
    Files.writeString(sub.resolve("value"), "two");
    denied(sub, () -> fails(() -> save(store, id, state, slot), "published a pack without a real folder"));
    fails(() -> save(store, id, state, slot.resolveSibling("absent")), "published a pack without its slot");
    Path device = Files.createSymbolicLink(slot.resolveSibling("slot.device"), sub);
    SlotPack.Progress progress = new SlotPack.Progress();
    SlotPack.pack(state, slot, PKG, java.io.OutputStream.nullOutputStream(), progress);
    check(progress.skipped == 2, "links in the slot and at the device path must be skipped");
    Files.delete(device);
    Files.createDirectory(device);
    denied(device, () -> fails(() -> save(store, id, state, slot), "denied device folder treated as missing"));
    fails(() -> store.save(id, PKG, store.newPack(id, PKG), SHA, List.of()), "committed a missing replacement");
    check(Files.readString(meta).equals(good) && Arrays.equals(original, Files.readAllBytes(old)), "failed pack replaced data");

    Path stray = Files.setLastModifiedTime(next, OLD);
    Path tmp = Files.setLastModifiedTime(Files.createFile(meta.resolveSibling("meta.properties.1.tmp")), OLD);
    Path orphan = Files.setLastModifiedTime(Files.createFile(store.newPack(store.id("aborted"), PKG)), OLD);
    Path fresh = Files.createFile(store.newPack(store.id("aborted"), PKG));
    store.sweep();
    check(Files.notExists(stray) && Files.notExists(tmp) && Files.notExists(orphan), "abandoned files remain");
    check(Files.exists(fresh) && Files.exists(old), "removed fresh or current pack");
    Files.writeString(device.resolve("setting"), "present");
    Path replacement = save(store, id, state, slot);
    check(Files.notExists(old) && store.find(id, PKG).zip().equals(replacement), "successful replacement");
    SlotPack.unpack(replacement, state.resolve("updated"));
    check(Files.readString(state.resolve("updated/sub/value")).equals("two")
        && Files.readString(state.resolve("updated.device/setting")).equals("present"), "replacement lost data");
    Path second = save(store, store.id("second"), state, slot);
    age(meta, 2);
    store.touch(id, PKG);
    check(store.find(id, PKG).used() >= NOW, "touch failed");
    age(second.resolveSibling("meta.properties"), 1);
    Path third = save(store, store.id("third"), state, slot);
    check(Files.notExists(second) && Files.exists(replacement) && Files.exists(third), "least recently used");
    age(meta, 15);
    age(third.resolveSibling("meta.properties"), 15);
    check(store.take(store.id("third")), "could not reserve third key");
    store.sweep();
    check(Files.notExists(replacement) && Files.exists(third), "expiry or busy protection");
    System.out.println("kept store: ok");
  }

  private static void age(Path meta, int days) throws IOException {
    Files.writeString(meta, Files.readString(meta).replaceAll("(?m)^(used|saved)=.*$", "$1=" + (NOW - days * 86_400_000L)));
  }
}
