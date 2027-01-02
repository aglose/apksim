package dev.apksim;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Path;
import java.util.ArrayDeque;
import java.util.Enumeration;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Whether a build accepts certificates issued by a CA its device's user installed (issue 707): what decides if a
 * device session's network inspector can read the app's TLS. Read from the APK alone, as Android reads it: an app
 * targeting API 23 or lower with no network security config trusts user CAs; otherwise only a config that lists
 * `<certificates src="user"/>` among its trust anchors does, and a `<debug-overrides>` section counts only in a
 * debuggable build.
 *
 * <p>The config file is found by its root element among the APK's `res/` XML files, not through the resource table:
 * a build names it by a resource id, and its file name may be shortened.
 */
public final class UserCaTrust {
  private UserCaTrust() {}

  /** `trusts`: some connection of the app may accept a user CA (one domain's config is enough); `why`: for a person. */
  public record Verdict(boolean trusts, String why) {}

  private static final int MAX_XML = 1 << 20, MAX_FILES = 20_000;

  public static Verdict of(Path apk) {
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      ZipEntry me = zip.getEntry("AndroidManifest.xml");
      if (me == null) return new Verdict(false, "the build has no manifest");
      boolean[] debuggable = {false}, hasConfig = {false};
      int[] target = {0};
      Axml.parse(read(zip, me), Integer.MAX_VALUE, false, (name, attrs) -> {
        if (name.equals("application")) {
          debuggable[0] = "true".equals(attrs.get("android:debuggable"));
          hasConfig[0] = attrs.containsKey("android:networkSecurityConfig");
        } else if (name.equals("uses-sdk")) {
          try {
            target[0] = Integer.parseInt(attrs.getOrDefault("android:targetSdkVersion", attrs.getOrDefault("android:minSdkVersion", "0")));
          } catch (NumberFormatException e) {
            // a code name: a new platform
            target[0] = 10_000;
          }
        }
      });
      if (!hasConfig[0]) {
        return target[0] > 0 && target[0] <= 23 ? new Verdict(true, "the build targets API " + target[0] + ", which trusts user-installed CAs")
            : new Verdict(false, "the build does not trust user-installed CAs (it has no network security config, and apps targeting API 24 or higher trust only the system's)");
      }
      boolean user = false, debugOnly = false;
      int seen = 0;
      for (Enumeration<? extends ZipEntry> en = zip.entries(); en.hasMoreElements() && seen < MAX_FILES; ) {
        ZipEntry e = en.nextElement();
        String n = e.getName();
        if (!n.startsWith("res/") || !n.endsWith(".xml") || e.getSize() > MAX_XML) continue;
        seen++;
        byte[] raw = read(zip, e);
        Scan s = new Scan();
        try {
          Axml.parse(raw, Integer.MAX_VALUE, false, s);
        } catch (RuntimeException notBinaryXml) {
          continue;
        }
        if (!s.isConfig) continue;
        user |= s.user;
        debugOnly |= s.debugUser;
      }
      if (user) return new Verdict(true, "the build's network security config trusts user-installed CAs");
      if (debugOnly && debuggable[0]) return new Verdict(true, "the build is debuggable and its network security config's debug-overrides trust user-installed CAs");
      if (debugOnly) return new Verdict(false, "the build's network security config trusts user-installed CAs only in its debug-overrides, and this build is not debuggable");
      return new Verdict(false, "the build's network security config does not trust user-installed CAs (no <certificates src=\"user\"/>)");
    } catch (IOException | RuntimeException e) {
      return new Verdict(false, "the build's network security config could not be read (" + e.getMessage() + ")");
    }
  }

  private static byte[] read(ZipFile zip, ZipEntry e) throws IOException {
    try (InputStream in = zip.getInputStream(e)) {
      byte[] b = in.readNBytes(MAX_XML + 1);
      if (b.length > MAX_XML) throw new IOException(e.getName() + " is over 1 MB");
      return b;
    }
  }

  /** One XML file: whether it is a network security config, and where it lists the user's CAs. */
  private static final RuntimeException NOT_A_CONFIG = new RuntimeException("not a network security config", null, false, false) {};

  private static final class Scan implements Axml.Visitor {
    boolean isConfig, user, debugUser, first = true;
    private final ArrayDeque<String> open = new ArrayDeque<>();

    @Override
    public void startTag(String name, Map<String, String> attrs) {
      if (first) {
        first = false;
        isConfig = name.equals("network-security-config");
        if (!isConfig) throw NOT_A_CONFIG;  // some other XML: its first tag is all that is read of it
      }
      if (isConfig && name.equals("certificates") && "user".equals(attrs.get("src"))) {
        if (open.contains("debug-overrides")) debugUser = true;
        else user = true;
      }
      open.push(name);
    }

    @Override
    public void endTag(String name) {
      if (!open.isEmpty()) open.pop();
    }
  }
}
