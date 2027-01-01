package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.io.*;
import java.nio.charset.Charset;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.jar.*;
import java.util.zip.*;

/**
 * ZipFile and JarFile over the installed APK or a file of the guest. The JDK's own reads the archive, so that a jar's
 * entries have their attributes and signers, and one that was changed after it was signed is refused.
 */
final class GuestZip implements Dynamic.Target {
  private final String path;
  private final ZipFile zip;

  private GuestZip(String path, ZipFile zip) { this.path = path; this.zip = zip; }

  /** {@code verify}: whether a jar's signatures count. {@code mode}: ZipFile.OPEN_READ, with or without OPEN_DELETE. */
  static void open(Vm vm, Obj self, String path, boolean verify, int mode, Charset names) throws IOException {
    if ((mode & ZipFile.OPEN_READ) == 0 || (mode & ~(ZipFile.OPEN_READ | ZipFile.OPEN_DELETE)) != 0)
      throw new IllegalArgumentException("Illegal mode: 0x" + Integer.toHexString(mode));
    boolean jar = vm.assignable(self.type, "Ljava/util/jar/JarFile;");
    Resources apk = installed(vm, path);
    Path host = apk != null ? apk.archive(path) : vm.storage.archive(path);
    if (host == null) throw new FileNotFoundException(path);
    ZipFile zip;
    try {
      // The copy of a guest's file goes with the last reader of it, at once where an open file has no need of its name.
      int how = apk != null ? ZipFile.OPEN_READ : ZipFile.OPEN_READ | ZipFile.OPEN_DELETE;
      zip = jar ? new JarFile(host.toFile(), verify, how) : new ZipFile(host.toFile(), how, names);
    } catch (IOException | RuntimeException e) {
      if (apk == null) Files.deleteIfExists(host);
      throw e;
    }
    if ((mode & ZipFile.OPEN_DELETE) != 0 && apk == null) vm.storage.remove(path);
    self.data = new GuestZip(path, zip);
  }

  /** The installed APK at a path: the app's, or in a test run the test's. Null for any other file. */
  private static Resources installed(Vm vm, String path) {
    if (vm.resources.archive(path) != null) return vm.resources;
    Resources test = vm.instrumentation == null ? null : vm.instrumentation.test;
    return test != null && test.path.equals(path) ? test : null;
  }

  /** One entry of an archive, for a jar: URL. */
  static byte[] entry(Vm vm, String path, String name) throws IOException {
    Resources apk = installed(vm, path);
    if (apk != null) {
      for (Resources.Source source : apk.installed()) if (source.path().equals(path)) {
        try (InputStream in = apk.file(source, name)) { return in == null ? null : in.readAllBytes(); }
      }
      return null;
    }
    try (ZipInputStream in = new ZipInputStream(new ByteArrayInputStream(vm.storage.read(path)))) {
      for (ZipEntry e; (e = in.getNextEntry()) != null;) if (e.getName().equals(name)) return in.readAllBytes();
      return null;
    }
  }

  public boolean matches(String key) {
    return switch (key.substring(0, key.indexOf('('))) {
      case "getName", "entries", "size", "getInputStream", "getEntry", "getJarEntry", "getManifest", "getComment", "stream", "close" -> true;
      default -> false;
    };
  }

  public Object call(Vm vm, String key, Object[] words) {
    try {
      return switch (key.substring(0, key.indexOf('('))) {
        case "close" -> { zip.close(); yield null; }
        case "getName" -> path;
        case "size" -> zip.size();
        case "entries" -> zip.entries();
        case "stream" -> zip.stream();
        case "getComment" -> zip.getComment();
        case "getManifest" -> ((JarFile) zip).getManifest();
        case "getInputStream" -> zip.getInputStream((ZipEntry) vm.bridge.toHost(java.util.Objects.requireNonNull(words[1], "entry"), ZipEntry.class));
        default -> zip.getEntry((String) java.util.Objects.requireNonNull(words[1], "name"));
      };
    } catch (IOException | IllegalStateException | SecurityException e) { throw new Vm.Thrown(e); }
  }
}
