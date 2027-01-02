package dev.apksim.art;

import java.io.File;
import java.io.IOException;
import java.nio.charset.Charset;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.jar.JarFile;

/**
 * Run by the build: writes the engine's and the JDK's classes, as this JVM lays them out, to a file beside the jar.
 * Launches map that file (a CDS archive) in place of reading, linking and keeping each class themselves. The options
 * for it are in art.options, which both launchers pass when it is there. The archive only fits the jar and the JVM that
 * made it. A different JVM may warn and fall back to loading classes from the jar.
 */
final class ClassArchive {
  /**
   * Where the archive is made to be mapped, on a Mac. The JDK's own choice, 32 GB, is in use there in most processes. Anywhere
   * else the JVM has to rewrite every pointer, and the pages become private memory.
   */
  private static final String MAC_BASE = "0x100000000000";

  private ClassArchive() {}

  public static void main(String[] args) throws Exception {
    if (args.length < 1) throw new IllegalArgumentException("expected OPTIONS [APK...]");
    Path options = Path.of(args[0]).toAbsolutePath();
    Path jar = Path.of(ClassArchive.class.getProtectionDomain().getCodeSource().getLocation().toURI());
    Path archive = jar.resolveSibling("art.jsa"), launch = jar.resolveSibling("art.options");
    Files.deleteIfExists(launch); // until there is a new archive
    Path made = Files.createTempFile(jar.getParent(), "art", ".jsa"), list = Files.createTempFile("apksim-art", ".classlist");
    try {
      Set<String> classes = new LinkedHashSet<>();
      for (int i = 1; i < args.length; i++) {
        run(options, List.of("-XX:DumpLoadedClassList=" + list, "-jar", jar.toString(), "--headless", "--no-network", "--exit-after-first-frame", args[i]));
        for (String line : Files.readAllLines(list, Charset.defaultCharset())) if (listed(line)) classes.add(line.replaceFirst(" id: .*", ""));
      }
      try (JarFile in = new JarFile(jar.toFile())) {
        in.stream().map(e -> e.getName()).filter(n -> n.endsWith(".class") && !n.endsWith("-info.class"))
            .forEach(n -> classes.add(n.substring(0, n.length() - 6)));
      }
      Files.write(list, classes, Charset.defaultCharset());
      if (Boolean.getBoolean("apksim.art.classListOnly")) {
        // The release travels to another machine. Only class names and VM directives travel with it.
        Files.copy(list, jar.resolveSibling("art.classlist"), StandardCopyOption.REPLACE_EXISTING);
        return;
      }
      Files.delete(made); // the JVM wants to make it
      List<String> dump = new ArrayList<>(List.of("-Xshare:dump", "-Xlog:cds=error", "-Xlog:cds*=error", "-XX:SharedClassListFile=" + list,
          "-XX:SharedArchiveFile=" + made, "-cp", jar.toString()));
      if (System.getProperty("os.name").startsWith("Mac")) dump.add(0, "-XX:SharedBaseAddress=" + MAC_BASE);
      run(options, dump);
      if (!Files.isRegularFile(made)) throw new IOException("the JVM wrote no class archive");
      allowRemoval(archive);
      Files.move(made, archive, StandardCopyOption.REPLACE_EXISTING);
      // The Windows launcher reads @files in the system code page even when the JVM defaults to UTF-8.
      Charset encoding = File.separatorChar == '\\' ? Charset.forName(System.getProperty("native.encoding")) : Charset.defaultCharset();
      Files.write(launch, List.of("-XX:ArchiveRelocationMode=0", argument("-XX:SharedArchiveFile=" + archive)), encoding);
      System.out.println("Built " + archive + " (" + (Files.size(archive) >> 20) + " MB)");
    } finally {
      Files.deleteIfExists(list);
      allowRemoval(made);
      Files.deleteIfExists(made);
    }
  }

  /** HotSpot marks its dump read-only. Windows then refuses both replacement and cleanup after a failed move. */
  private static void allowRemoval(Path file) throws IOException {
    if (File.separatorChar == '\\' && Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS))
      Files.setAttribute(file, "dos:readonly", false, LinkOption.NOFOLLOW_LINKS);
  }

  /** Comments, classes of other loaders and those the list gives by number cannot be named in another run's list. */
  static boolean listed(String line) {
    return !line.isBlank() && !line.startsWith("#") && !line.startsWith("[") && !line.contains(" source: ");
  }

  /** One argument in a java @file, where a backslash escapes and a space separates. */
  static String argument(String text) { return '"' + text.replace("\\", "\\\\").replace("\"", "\\\"") + '"'; }

  private static void run(Path options, List<String> args) throws IOException, InterruptedException {
    List<String> command = new ArrayList<>(List.of(Path.of(System.getProperty("java.home"), "bin", "java").toString(), "@" + options));
    command.addAll(args);
    File log = File.createTempFile("apksim-art", ".log");
    try {
      Process p = new ProcessBuilder(command).redirectErrorStream(true).redirectOutput(log).start();
      if (p.waitFor() != 0) throw new IOException(String.join(" ", command) + " failed:\n" + Files.readString(log.toPath(), Charset.defaultCharset()));
    } finally { log.delete(); }
  }
}
