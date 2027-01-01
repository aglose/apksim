package dev.apksim.art;

import java.io.*;
import java.util.*;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.zip.ZipInputStream;

/** A child loader's ARM64 linker namespace. The only input is the guest filesystem.
 * No path from this class goes to a host file API, a host loader or a subprocess. */
final class GuestDexNative {
  private static final int LIMIT = 64 << 20;
  final Vm vm;
  final Vm.Obj loader;
  final List<Long> roots = new CopyOnWriteArrayList<>();
  GuestDexNative(Vm vm, Vm.Obj loader) { this.vm = vm; this.loader = loader; }

  String resolve(String file) {
    if (file.startsWith("/")) return file;
    if (!file.matches("lib[a-zA-Z0-9_+.-]{1,200}\\.so")) throw new UnsatisfiedLinkError("invalid child library name");
    String path = vm.loaders.childLibrary(loader, file);
    if (path == null) throw new UnsatisfiedLinkError("ClassLoader couldn't find \"" + file + "\"");
    return path;
  }

  record Entry(String path, String file, String archive, String member, String id) {}

  Entry entry(String path) { return entry(vm.storage, path); }

  private static Entry entry(GuestFiles storage, String path) {
    int at = path.indexOf("!/");
    String file = path.substring(path.lastIndexOf('/') + 1);
    String archive = at < 0 ? path : path.substring(0, at);
    String member = at < 0 ? null : path.substring(at + 2);
    GuestFiles.Info info = storage.info(archive);
    if (!archive.startsWith("/") || info == null || !info.own() || info.folder() || info.size() > LIMIT
        || !file.matches("lib[a-zA-Z0-9_+.-]{1,200}\\.so")
        || member != null && !member.equals("lib/arm64-v8a/" + file))
      throw new UnsatisfiedLinkError("expected a guest ARM64 library");
    return new Entry(path, file, archive, member, info.id() + ":" + (member == null ? "" : member));
  }

  /** A native-only archive need not be on the DEX path. Probe the exact member with
   * the same guest ownership and size checks as a load, without defining any classes. */
  static boolean hasMember(GuestFiles storage, String path) {
    synchronized (storage) {
      try {
        Entry entry = entry(storage, path);
        try (var zip = new ZipInputStream(new BufferedInputStream(storage.open(entry.archive)))) {
          return seek(zip, entry.member);
        }
      } catch (IOException | UnsatisfiedLinkError unavailable) {
        return false; // Try the next library directory.
      }
    }
  }

  private static boolean seek(ZipInputStream zip, String member) throws IOException {
    long skipped = 0;
    int count = 0;
    for (var e = zip.getNextEntry(); e != null; e = zip.getNextEntry()) {
      if (member.equals(e.getName())) return true;
      if (++count > 100000 || (skipped += zip.skip(LIMIT + 1L - skipped)) > LIMIT)
        throw new IOException("oversized guest archive");
    }
    return false;
  }

  byte[] bytes(Entry entry) throws IOException {
    synchronized (vm.storage) {
      if (!entry(entry.path).id.equals(entry.id)) throw new IOException("guest library changed");
      try (var in = new BufferedInputStream(vm.storage.open(entry.archive))) {
        if (entry.member == null) return read(in);
        try (var zip = new ZipInputStream(in)) {
          if (seek(zip, entry.member)) return read(zip);
        }
      }
    }
    throw new IOException("missing " + entry.member);
  }

  private static byte[] read(InputStream in) throws IOException {
    byte[] data = in.readNBytes(LIMIT + 1);
    if (data.length > LIMIT) throw new IOException("oversized guest library");
    return data;
  }
}
