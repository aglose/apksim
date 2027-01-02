package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/** Media types and their file name extensions, from mime.txt. */
final class Mimes {
  private static final Map<String, String> TYPES = new HashMap<>(), EXTENSIONS = new HashMap<>();

  static {
    try (InputStream in = Mimes.class.getResourceAsStream("mime.txt")) {
      for (String line : new String(in.readAllBytes(), StandardCharsets.UTF_8).split("\\R")) {
        if (line.isEmpty() || line.startsWith("#")) continue;
        String[] part = line.split(" ");
        EXTENSIONS.put(part[0], part[1].startsWith("~") ? part[1].substring(1) : part[1]);
        for (int i = 1; i < part.length; i++) if (!part[i].startsWith("~")) TYPES.put(part[i], part[0]);
      }
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
  }

  private Mimes() {}

  static String type(String extension) { return TYPES.get(extension.toLowerCase(Locale.ROOT)); }
  static String extension(String type) { return EXTENSIONS.get(type.toLowerCase(Locale.ROOT)); }
}
