package dev.apksim;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Properties;

/**
 * {@code shares=PACKAGE[,PACKAGE]} in a plugin's descriptor, on both engines: the app has the classes of these packages and of those below them
 * too, by name, as it has a device's shared library (the Wear SDK, say). They see each other and Android, and no more of the plugin.
 */
public final class PluginShares {
  private PluginShares() {}

  public static List<String> read(Properties descriptor) throws IOException {
    List<String> out = new ArrayList<>();
    for (String item : descriptor.getProperty("shares", "").split(",")) {
      String name = item.strip();
      if (name.isEmpty()) continue;
      if (!name.matches("[A-Za-z_][\\w]*(\\.[A-Za-z_][\\w]*)+") || name.matches("(java|javax|android|dalvik|dev\\.apksim)(\\..*)?")) {
        throw new IOException("shares: not a package that a plugin may share: " + name);
      }
      out.add(name + ".");
    }
    return List.copyOf(out);
  }

  /** Whether the class NAME ("a.b.C") is in one of SHARES. */
  public static boolean has(List<String> shares, String name) {
    for (String share : shares) if (name.startsWith(share)) return true;
    return false;
  }
}
