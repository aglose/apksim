package dev.apksim.art;

import java.io.IOException;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.Files;
import java.nio.file.Path;
import static java.nio.file.LinkOption.NOFOLLOW_LINKS;

/** The caller chooses an output root. A test or its runner can name only ordinary children under it. */
final class TestFiles {
  private TestFiles() {}

  /** A file or folder may have this name here. A parameterized test's has a colon ("adds[0: 1, 2].txt"), which Windows cannot store. */
  static boolean named(String name) {
    if (name.isBlank() || name.equals(".") || name.equals("..") || name.contains("\\")) return false;
    return java.io.File.separatorChar == '/' || !(name.endsWith(".") || name.endsWith(" ") || name.contains(":"));
  }

  static Path directory(Path root, Path relative, boolean create) throws IOException {
    Path dir = root.toAbsolutePath().normalize();
    if (create) Files.createDirectories(dir);
    if (!Files.isDirectory(dir, NOFOLLOW_LINKS)) throw new IOException("invalid output root " + dir);
    dir = dir.toRealPath();
    if (relative.getRoot() != null) throw new IOException("absolute test path");
    for (Path part : relative) {
      String name = part.toString();
      if (!named(name)) throw new IOException("invalid output directory " + name);
      Path child = dir.resolve(part);
      if (create) try {
        Files.createDirectory(child);
      } catch (FileAlreadyExistsException exists) {
        // Another worker may have made it. Check its type and real location below.
      }
      if (!Files.isDirectory(child, NOFOLLOW_LINKS) || !child.toRealPath().equals(child))
        throw new IOException("invalid output directory " + child);
      dir = child;
    }
    return dir;
  }
}
