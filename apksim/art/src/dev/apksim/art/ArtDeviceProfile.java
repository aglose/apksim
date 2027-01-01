package dev.apksim.art;

import dev.apksim.net.BrowserJson;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.*;

/** Expands {@code --device-profile FILE} (.json or .properties) into ART CLI options, matching device-profile-args.py. */
final class ArtDeviceProfile {
  private static final Set<String> KINDS = Set.of("phone", "foldable", "tablet", "desktop", "tv", "watch");
  private static final Set<String> KEYS = Set.of("device", "size", "density", "kind", "locale", "timezone",
      "fontScale", "clock", "night", "appearance", "refreshRate", "sensors", "location", "build", "features",
      "settings", "permissions", "comment");

  private ArtDeviceProfile() {}

  static List<String> expand(Path file, boolean skipDevice) {
    if (!Files.isRegularFile(file)) throw new IllegalArgumentException("--device-profile: cannot read " + file);
    String content;
    try { content = Files.readString(file, StandardCharsets.UTF_8); }
    catch (IOException e) { throw new IllegalArgumentException("--device-profile: cannot read " + file + ": " + e.getMessage()); }
    if (file.getFileName().toString().endsWith(".json")) return expandJson(file, content, skipDevice);
    return expandProperties(content, skipDevice);
  }

  private static List<String> expandProperties(String content, boolean skipDevice) {
    List<String> out = new ArrayList<>();
    String size = "", dpi = "";
    for (String line : content.split("\\R")) {
      if (line.isEmpty() || line.startsWith("#") || !line.contains("=")) continue;
      int eq = line.indexOf('=');
      String k = line.substring(0, eq), v = line.substring(eq + 1);
      if (k.equals("display.size")) size = v;
      else if (k.equals("display.density")) dpi = v;
      else if (k.startsWith("build.")) { out.add("--build"); out.add(k.substring(6) + "=" + v); }
      else if (k.startsWith("feature.")) {
        out.add("--feature");
        out.add(v.equals("false") ? k.substring(8) + "=false" : k.substring(8));
      } else if (k.startsWith("setting.")) { out.add("--setting"); out.add(k.substring(8) + "=" + v); }
    }
    if (!skipDevice) {
      if (!size.isEmpty() && !dpi.isEmpty()) {
        out.add("--device");
        out.add(size + "px@" + dpi + "dpi");
      } else if (!size.isEmpty() || !dpi.isEmpty()) {
        throw new IllegalArgumentException("--device-profile: display.size and display.density go together");
      }
    }
    return out;
  }

  @SuppressWarnings("unchecked")
  private static List<String> expandJson(Path file, String content, boolean skipDevice) {
    Map<String, Object> raw;
    try { raw = BrowserJson.parseObject(content); }
    catch (RuntimeException e) { throw new IllegalArgumentException("device profile: " + file + " is not JSON: " + e.getMessage()); }
    for (String k : raw.keySet()) {
      if (!KEYS.contains(k)) throw new IllegalArgumentException("device profile: unknown key '" + k + "'");
    }
    Map<String, Object> p = new LinkedHashMap<>(raw);
    if (skipDevice) {
      p.remove("device"); p.remove("size"); p.remove("density"); p.remove("kind");
    }
    List<String> out = new ArrayList<>();
    Object size = p.get("size"), density = p.get("density");
    if (p.containsKey("device") && (size != null || density != null))
      throw new IllegalArgumentException("device profile: device and size/density say the same thing: give one");
    if (size != null || density != null) {
      if (size == null || density == null)
        throw new IllegalArgumentException("device profile: size and density go together");
      if (!(size instanceof List<?> list) || list.size() != 2
          || !(list.get(0) instanceof Number w) || !(list.get(1) instanceof Number h)
          || w.doubleValue() != Math.rint(w.doubleValue()) || h.doubleValue() != Math.rint(h.doubleValue())
          || w.intValue() <= 0 || h.intValue() <= 0)
        throw new IllegalArgumentException("device profile: size is [width, height] in pixels");
      if (!(density instanceof Number dn) || dn.doubleValue() < 120 || dn.doubleValue() > 640)
        throw new IllegalArgumentException("device profile: density is dpi, 120-640");
      String dpiStr = String.format(Locale.ROOT, "%.4f", dn.doubleValue()).replaceAll("0+$", "").replaceAll("\\.$", "");
      out.add("--device");
      out.add(w.intValue() + "x" + h.intValue() + "px@" + dpiStr + "dpi");
    } else if (p.containsKey("device")) {
      out.add("--device");
      out.add(text(p.get("device"), "device"));
    }
    if (p.containsKey("kind")) {
      String k = text(p.get("kind"), "kind");
      if (!KINDS.contains(k)) throw new IllegalArgumentException("device profile: invalid kind " + k);
      out.add("--device-kind");
      out.add(k);
    }
    if (p.containsKey("locale")) { out.add("--locale"); out.add(text(p.get("locale"), "locale")); }
    if (p.containsKey("timezone")) { out.add("--timezone"); out.add(text(p.get("timezone"), "timezone")); }
    if (p.containsKey("fontScale")) { out.add("--font-scale"); out.add(text(p.get("fontScale"), "fontScale")); }
    if (p.containsKey("clock")) { out.add("--clock"); out.add(text(p.get("clock"), "clock")); }
    if (p.containsKey("night") && p.containsKey("appearance"))
      throw new IllegalArgumentException("device profile: night and appearance say the same thing: give one");
    if (p.containsKey("night")) {
      if (!(p.get("night") instanceof Boolean b)) throw new IllegalArgumentException("device profile: night is true or false");
      out.add("--appearance");
      out.add(b ? "dark" : "light");
    }
    if (p.containsKey("appearance")) {
      String a = text(p.get("appearance"), "appearance");
      if (!a.equals("dark") && !a.equals("light")) throw new IllegalArgumentException("device profile: appearance is dark or light");
      out.add("--appearance");
      out.add(a);
    }
    if (p.containsKey("refreshRate")) {
      if (!(p.get("refreshRate") instanceof Number rn) || rn.doubleValue() != Math.rint(rn.doubleValue())
          || rn.intValue() < 1 || rn.intValue() > 120)
        throw new IllegalArgumentException("device profile: refreshRate is a whole number, 1-120");
      out.add("--max-fps");
      out.add(Integer.toString(rn.intValue()));
    }
    if (p.get("sensors") instanceof Map<?, ?> sensors) {
      for (var e : sensors.entrySet()) {
        String name = String.valueOf(e.getKey());
        if (!name.matches("[a-z-]+")) throw new IllegalArgumentException("device profile: sensor name " + name);
        out.add("--sensor");
        out.add(name + "=" + text(e.getValue(), "sensor " + name));
      }
    }
    if (p.containsKey("location")) {
      Object loc = p.get("location");
      String locStr;
      if (loc instanceof List<?> l && l.size() == 2 && l.get(0) instanceof Number a && l.get(1) instanceof Number b) {
        locStr = String.format(Locale.ROOT, "%.7f,%.7f", a.doubleValue(), b.doubleValue());
      } else if (loc instanceof String s) {
        locStr = s.replace(" ", "");
      } else {
        throw new IllegalArgumentException("device profile: location is [lat, lng] or \"lat,lng\"");
      }
      if (!locStr.matches("-?\\d+(\\.\\d+)?,-?\\d+(\\.\\d+)?"))
        throw new IllegalArgumentException("device profile: location is [lat, lng] or \"lat,lng\"");
      out.add("--location");
      out.add(locStr);
    }
    if (p.get("build") instanceof Map<?, ?> build) {
      for (var e : build.entrySet()) {
        String k = String.valueOf(e.getKey());
        if (!k.matches("[A-Za-z0-9_.]+")) throw new IllegalArgumentException("device profile: build field " + k);
        out.add("--build");
        out.add(k + "=" + text(e.getValue(), "build " + k));
      }
    }
    if (p.get("features") instanceof Map<?, ?> fmap) {
      for (var e : fmap.entrySet()) {
        String k = String.valueOf(e.getKey());
        out.add("--feature");
        out.add(Boolean.TRUE.equals(e.getValue()) ? k : k + "=false");
      }
    } else if (p.get("features") instanceof List<?> flist) {
      for (Object f : flist) { out.add("--feature"); out.add(text(f, "feature")); }
    }
    if (p.get("settings") instanceof Map<?, ?> smap) {
      for (var e : smap.entrySet()) {
        String k = String.valueOf(e.getKey());
        if (!k.matches("(global|secure|system):[^=\\n\\r]+")) throw new IllegalArgumentException("device profile: setting " + k);
        out.add("--setting");
        out.add(k + "=" + text(e.getValue(), "setting " + k));
      }
    }
    if (p.containsKey("permissions")) { out.add("--permissions"); out.add(text(p.get("permissions"), "permissions")); }
    return out;
  }

  private static String text(Object v, String what) {
    if (v instanceof Boolean || !(v instanceof String || v instanceof Number))
      throw new IllegalArgumentException("device profile: " + what + " must be a string or number");
    String s = v instanceof Number n && n.doubleValue() == Math.rint(n.doubleValue())
        ? Long.toString(n.longValue()) : String.valueOf(v);
    if (s.indexOf('\n') >= 0 || s.indexOf('\r') >= 0 || s.indexOf('\0') >= 0)
      throw new IllegalArgumentException("device profile: " + what + " has a line break");
    return s;
  }
}
