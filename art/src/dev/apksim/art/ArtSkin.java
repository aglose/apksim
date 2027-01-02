package dev.apksim.art;

import dev.apksim.DeviceProfile;
import dev.apksim.art.Vm.Obj;
import dev.apksim.net.BrowserJson;
import java.awt.*;
import java.awt.geom.AffineTransform;
import java.awt.geom.RoundRectangle2D;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.net.URI;
import java.net.URL;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.List;
import java.util.regex.Pattern;
import javax.imageio.ImageIO;

/**
 * Device skins on ART ({@code --skin NAME}, {@code skin}, {@code shot --skin}): loads {@code skin.json} from the skin
 * store, {@code APKSIM_SKINS}, or built-in skins; computes frame/screen/cutout/corner geometry; exposes DisplayCutout
 * and RoundedCorner to the guest; and composites the frame around rendered screenshots or window frames.
 */
final class ArtSkin {
  private static final Pattern NAME = Pattern.compile("[a-z0-9-]+");
  private static final Set<String> KINDS = Set.of("phone", "foldable", "tablet", "desktop", "tv", "watch");

  record Layout(int quarterTurns, double k, int outerW, int outerH, int holeX, int holeY, int holeW, int holeH,
      int screenX, int screenY, int screenW, int screenH, int cornerRadius, int[] cutout) {}

  static final class Data {
    String name, title, frame = "frame.png", frameLand, mask, device, kind;
    int x, y, width, height, cornerRadius;
    Map<String, Object> cutout;
    Path dir;
    Data cover;
  }

  private volatile Data skin;
  private byte[] frame, frameLand, mask, coverFrame;
  private int frameW, frameH, coverW, coverH;
  private byte[] cachedImgBytes;
  private int cachedTurns = -1;
  private BufferedImage cachedTurnedFrame;

  private static volatile Path builtin;
  private static boolean builtinTried;

  private ArtSkin() {}

  static ArtSkin of(Vm vm) { return vm.state(ArtSkin.class, v -> new ArtSkin()); }

  Data current() { return skin; }

  String name() {
    Data s = skin;
    return s == null ? null : s.name;
  }

  private Data part(Framework fw, Data s) {
    return s != null && s.cover != null && coverFrame != null && ArtFold.spec(fw.profile) != null
        && ArtFold.of(fw.vm).closed() ? s.cover : s;
  }

  /** Search order: apksim.skinsDir / APKSIM_SKINS_DIR / ~/.apksim/skins, apksim.skinsShared / APKSIM_SKINS, built-in. */
  static Path storeDir() {
    String d = setting("apksim.skinsDir", "APKSIM_SKINS_DIR");
    if (d != null && !d.isEmpty()) return Path.of(d);
    return Path.of(System.getProperty("user.home"), ".apksim", "skins");
  }

  static List<Path> sharedDirs() {
    List<Path> out = new ArrayList<>();
    String s = setting("apksim.skinsShared", "APKSIM_SKINS");
    if (s != null) for (String p : s.split(":")) if (!p.isEmpty()) out.add(Path.of(p));
    return out;
  }

  private static synchronized Path builtinDir() {
    if (builtinTried) return builtin;
    builtinTried = true;
    try {
      URL u = ArtSkin.class.getResource("/dev/apksim/skins");
      if (u != null) {
        if (u.getProtocol().equals("jar")) {
          String spec = u.toString();
          URI jar = URI.create(spec.substring(0, spec.indexOf("!/")));
          FileSystem fs;
          try { fs = FileSystems.newFileSystem(jar, Map.of("accessMode", "readOnly")); }
          catch (FileSystemAlreadyExistsException e) { fs = FileSystems.getFileSystem(jar); }
          builtin = fs.getPath("/dev/apksim/skins");
        } else {
          builtin = Path.of(u.toURI());
        }
        return builtin;
      }
      Path local = Path.of("runtime/src/main/resources/dev/apksim/skins");
      if (Files.isDirectory(local)) builtin = local;
    } catch (Exception ignored) {
      builtin = null;
    }
    return builtin;
  }

  private static String setting(String prop, String env) {
    String v = System.getProperty(prop);
    return v != null ? v : System.getenv(env);
  }

  private static List<Path> searchDirs() {
    List<Path> dirs = new ArrayList<>();
    dirs.add(storeDir());
    dirs.addAll(sharedDirs());
    Path b = builtinDir();
    if (b != null) dirs.add(b);
    return dirs;
  }

  static Data lookup(String name) throws IOException {
    if (name == null || !NAME.matcher(name).matches())
      throw new IOException("\"" + name + "\" is not a skin name (letters a-z, digits and - only)");
    for (Path base : searchDirs()) {
      Path d = base.resolve(name);
      if (!Files.isRegularFile(d.resolve("skin.json"))) continue;
      return readJson(d);
    }
    throw new IOException("no skin named " + name + " (apksim skin list)");
  }

  @SuppressWarnings("unchecked")
  private static Data readJson(Path dir) throws IOException {
    Path file = dir.resolve("skin.json");
    Map<String, Object> m;
    try { m = BrowserJson.parseObject(Files.readString(file, StandardCharsets.UTF_8)); }
    catch (RuntimeException e) { throw new IOException("skin.json: " + e.getMessage()); }
    Data s = new Data();
    s.dir = dir;
    s.name = str(m, "name");
    s.title = m.get("title") instanceof String t ? t : s.name;
    if (m.get("frame") instanceof String fr) s.frame = fr;
    s.frameLand = m.get("frame-land") instanceof String fl ? fl : (m.get("frameLand") instanceof String fl2 ? fl2 : null);
    s.mask = m.get("mask") instanceof String mk ? mk : null;
    if (!(m.get("screen") instanceof Map<?, ?> scr)) throw new IOException("skin.json has no \"screen\" object");
    Map<String, Object> sm = (Map<String, Object>) scr;
    s.x = num(sm, "x", "screen");
    s.y = num(sm, "y", "screen");
    s.width = num(sm, "width", "screen");
    s.height = num(sm, "height", "screen");
    s.cornerRadius = sm.get("cornerRadius") == null ? 0 : num(sm, "cornerRadius", "screen");
    s.device = str(m, "device");
    s.kind = m.get("kind") instanceof String k ? k : null;
    s.cutout = m.get("cutout") instanceof Map<?, ?> c ? (Map<String, Object>) c : null;
    if (m.get("cover") instanceof Map<?, ?> cmRaw) {
      Map<String, Object> cm = (Map<String, Object>) cmRaw;
      if (!(cm.get("frame") instanceof String) || !(cm.get("screen") instanceof Map<?, ?>))
        throw new IOException("skin.json's \"cover\" needs \"frame\" and \"screen\"");
      Map<String, Object> cs = (Map<String, Object>) cm.get("screen");
      Data c = new Data();
      c.dir = dir;
      c.name = s.name;
      c.title = s.title;
      c.device = s.device;
      c.kind = s.kind;
      c.frame = (String) cm.get("frame");
      c.x = num(cs, "x", "cover.screen");
      c.y = num(cs, "y", "cover.screen");
      c.width = num(cs, "width", "cover.screen");
      c.height = num(cs, "height", "cover.screen");
      c.cornerRadius = cs.get("cornerRadius") == null ? 0 : num(cs, "cornerRadius", "cover.screen");
      c.cutout = cm.get("cutout") instanceof Map<?, ?> cc ? (Map<String, Object>) cc : null;
      s.cover = c;
    }
    return s;
  }

  private static String str(Map<String, Object> m, String k) throws IOException {
    if (!(m.get(k) instanceof String s) || s.isEmpty()) throw new IOException("skin.json has no \"" + k + "\"");
    return s;
  }

  private static int num(Map<String, Object> m, String k, String where) throws IOException {
    if (!(m.get(k) instanceof Number n)) throw new IOException("skin.json: " + where + "." + k + " must be a number");
    double d = n.doubleValue();
    if (d != Math.rint(d)) throw new IOException("skin.json: " + where + "." + k + " must be a whole number of pixels, not " + d);
    return (int) d;
  }

  private static int[] pngSize(byte[] png, String what) throws IOException {
    if (png.length < 24 || png[0] != (byte) 0x89 || png[1] != 'P' || png[2] != 'N' || png[3] != 'G')
      throw new IOException(what + " is not a PNG");
    ByteBuffer b = ByteBuffer.wrap(png);
    return new int[] {b.getInt(16), b.getInt(20)};
  }

  private static boolean unsafeRelativePath(String f) {
    if (f == null) return false;
    if (f.contains("..") || f.startsWith("/") || f.contains("\\") || f.contains(":")) return true;
    try { return Path.of(f).isAbsolute(); }
    catch (InvalidPathException e) { return true; }
  }

  private void loadImages(Vm vm, Data s) throws IOException {
    for (String f : new String[] {s.frame, s.frameLand, s.mask}) {
      if (unsafeRelativePath(f))
        throw new IOException("skin " + s.name + ": " + f + " must be a file inside the skin's folder");
    }
    byte[] f = Files.readAllBytes(s.dir.resolve(s.frame));
    int[] fs = pngSize(f, s.frame);
    DeviceProfile spec = DisplayControls.resolve(vm, s.device);
    if (spec == null) throw new IOException("skin " + s.name + ": unknown device \"" + s.device + "\"");
    if (s.width <= 0 || s.height <= 0) throw new IOException("skin " + s.name + ": the screen is " + s.width + "x" + s.height);
    if (s.cornerRadius < 0) throw new IOException("skin " + s.name + ": screen.cornerRadius is negative");
    if (s.x < 0 || s.y < 0 || s.x + s.width > fs[0] || s.y + s.height > fs[1])
      throw new IOException("skin " + s.name + ": the screen does not fit in " + s.frame);
    // Check aspect against the device's open display (a folding skin's main screen matches its open display).
    ArtFold.Spec foldSpec = ArtFold.spec(s.device);
    int devW = foldSpec != null ? foldSpec.display(ArtFold.State.OPEN).widthPx() : spec.widthPx();
    int devH = foldSpec != null ? foldSpec.display(ArtFold.State.OPEN).heightPx() : spec.heightPx();
    double a = (double) s.width / s.height, b = (double) devW / devH;
    if (Math.abs(a / b - 1) > 0.01)
      throw new IOException("skin " + s.name + ": the screen is " + s.width + "x" + s.height + " px but device " + s.device
          + " is " + devW + "x" + devH + " px (the aspect may differ by at most 1%)");
    if (s.kind != null && !KINDS.contains(s.kind))
      throw new IOException("skin " + s.name + ": kind \"" + s.kind + "\" is not one apksim knows");
    byte[] fl = null;
    if (s.frameLand != null) {
      fl = Files.readAllBytes(s.dir.resolve(s.frameLand));
      int[] fls = pngSize(fl, s.frameLand);
      if (fls[0] != fs[1] || fls[1] != fs[0]) fl = null;
    }
    byte[] m = s.mask == null ? null : Files.readAllBytes(s.dir.resolve(s.mask));
    if (m != null) {
      int[] ms = pngSize(m, s.mask);
      if (ms[0] != s.width || ms[1] != s.height)
        throw new IOException("skin " + s.name + ": mask " + s.mask + " is " + ms[0] + "x" + ms[1] + " but the screen is " + s.width + "x" + s.height);
    }
    byte[] cf = null;
    int[] cfs = null;
    if (s.cover != null) {
      Data c = s.cover;
      if (unsafeRelativePath(c.frame))
        throw new IOException("skin " + s.name + ": " + c.frame + " must be a file inside the skin's folder");
      cf = Files.readAllBytes(s.dir.resolve(c.frame));
      cfs = pngSize(cf, c.frame);
      if (c.width <= 0 || c.height <= 0 || c.cornerRadius < 0 || c.x < 0 || c.y < 0 || c.x + c.width > cfs[0] || c.y + c.height > cfs[1])
        throw new IOException("skin " + s.name + ": the cover screen does not fit in " + c.frame);
    }
    frame = f;
    frameW = fs[0];
    frameH = fs[1];
    frameLand = fl;
    mask = m;
    coverFrame = cf;
    if (cf != null) { coverW = cfs[0]; coverH = cfs[1]; }
    cachedImgBytes = null;
    cachedTurns = -1;
    cachedTurnedFrame = null;
  }

  private void clear() {
    skin = null;
    frame = frameLand = mask = coverFrame = null;
    cachedImgBytes = null;
    cachedTurns = -1;
    cachedTurnedFrame = null;
  }

  static boolean fits(Data s, DeviceProfile d, int w, int h) {
    return fitsPart(s, w, h) || (s.cover != null && ArtFold.spec(d) != null && fitsPart(s.cover, w, h));
  }

  private static boolean fitsPart(Data s, int w, int h) {
    double a = (double) Math.max(s.width, s.height) / Math.min(s.width, s.height);
    double b = (double) Math.max(w, h) / Math.min(w, h);
    return Math.abs(a / b - 1) <= 0.01;
  }

  /** Resolves `--skin NAME` at launch: returns the device name to use if `--device` was omitted. */
  void launch(Framework fw, String skinName, boolean explicitDevice, String explicitKind) {
    if (skinName == null || skinName.isEmpty() || skinName.equals("off")) return;
    Data s;
    try {
      s = lookup(skinName);
      loadImages(fw.vm, s);
    } catch (IOException e) {
      throw new IllegalArgumentException("--skin: " + e.getMessage());
    }
    if (!explicitDevice) {
      DisplayControls.device(fw, s.device, explicitKind != null ? explicitKind : s.kind);
    } else if (!fits(s, fw.profile, fw.width, fw.height)) {
      System.err.println("[apksim] --skin " + skinName + ": --device " + fw.profile.name() + " (" + fw.width + "x" + fw.height
          + " px) does not have the skin's screen shape (" + s.width + "x" + s.height + "), so no skin is drawn");
      clear();
      return;
    } else if (explicitKind == null && fw.profile.name().equals(s.device) && s.kind != null && !s.kind.equals(fw.profile.kind())) {
      DisplayControls.device(fw, s.device, s.kind);
    }
    skin = s;
  }

  void displayChanged(Framework fw) {
    Data s = skin;
    if (s != null && !fits(s, fw.profile, fw.width, fw.height)) clear();
  }

  String command(Framework fw, String arg) {
    String trimmed = arg.trim();
    if (trimmed.isEmpty()) return describe(fw);
    if (trimmed.equals("off")) {
      clear();
      refreshWindows(fw);
      return "ok";
    }
    Data s;
    try {
      s = lookup(trimmed);
      loadImages(fw.vm, s);
    } catch (IOException e) {
      return "error: " + e.getMessage();
    }
    skin = s;
    if (!fits(s, fw.profile, fw.width, fw.height)) {
      DisplayControls.device(fw, s.device, s.kind);
      SensorControls.deviceChanged(fw.vm);
      Vibrations.deviceChanged(fw.vm);
      fw.windows.touchMode = !fw.tv;
      int mask = Configs.of(fw.vm).refresh();
      fw.configurationChanged(mask);
    }
    refreshWindows(fw);
    return "ok";
  }

  static void refreshWindows(Framework fw) {
    for (Win win : fw.windows.shown()) {
      win.insetsDirty = true;
      win.requestLayout();
    }
    fw.tick();
  }

  Layout layout(Framework fw) {
    Data s = part(fw, skin);
    if (s == null) return null;
    int fwImg = s != skin ? coverW : frameW, fhImg = s != skin ? coverH : frameH;
    if (fwImg <= 0 || fhImg <= 0) return null;
    int w = fw.width, h = fw.height;
    int q = fw.rotation & 3;
    boolean screenLand = (q % 2 == 1) ? s.height > s.width : s.width > s.height;
    boolean displayLand = w > h;
    if (w != h && s.width != s.height && screenLand != displayLand) q = (q + 1) & 3;
    int[] sr = turnRect(s.x, s.y, s.width, s.height, q, fwImg, fhImg);
    double k = w >= h ? (double) w / Math.max(sr[2], 1) : (double) h / Math.max(sr[3], 1);
    if (w == h) k = Math.min((double) w / sr[2], (double) h / sr[3]);
    int outerW = (int) Math.round((q % 2 == 1 ? fhImg : fwImg) * k);
    int outerH = (int) Math.round((q % 2 == 1 ? fwImg : fhImg) * k);
    int hx = (int) Math.round(sr[0] * k), hy = (int) Math.round(sr[1] * k);
    int hw = (int) Math.round(sr[2] * k), hh = (int) Math.round(sr[3] * k);
    int sx = hx + (hw - w) / 2;
    int sy = hy + (hh - h) / 2;
    int radius = (int) Math.round(s.cornerRadius * k);
    return new Layout(q, k, outerW, outerH, hx, hy, hw, hh, sx, sy, w, h, radius, cutoutBounds(s, q, k, sx, sy, w, h, fwImg, fhImg));
  }

  private static int[] cutoutBounds(Data s, int q, double k, int sx, int sy, int w, int h, int fwImg, int fhImg) {
    Map<String, Object> c = s.cutout;
    if (c == null) return null;
    double cx = dbl(c.get("x")), cy = dbl(c.get("y"));
    double hw, hh;
    if (c.get("width") instanceof Number && c.get("height") instanceof Number) {
      hw = dbl(c.get("width")) / 2;
      hh = dbl(c.get("height")) / 2;
    } else if (c.get("radius") instanceof Number) {
      hw = hh = dbl(c.get("radius"));
    } else {
      return null;
    }
    int[] r = turnRect((int) Math.round(cx - hw), (int) Math.round(cy - hh), (int) Math.round(hw * 2), (int) Math.round(hh * 2), q, fwImg, fhImg);
    int l = Math.max(0, (int) Math.floor(r[0] * k) - sx);
    int t = Math.max(0, (int) Math.floor(r[1] * k) - sy);
    int rr = Math.min(w, (int) Math.ceil((r[0] + r[2]) * k) - sx);
    int b = Math.min(h, (int) Math.ceil((r[1] + r[3]) * k) - sy);
    return rr > l && b > t ? new int[] {l, t, rr, b} : null;
  }

  private static double dbl(Object o) { return o instanceof Number n ? n.doubleValue() : 0; }

  static int[] turnRect(int x, int y, int w, int h, int q, int fw, int fh) {
    return switch (q & 3) {
      case 1 -> new int[] {y, fw - x - w, h, w};
      case 2 -> new int[] {fw - x - w, fh - y - h, w, h};
      case 3 -> new int[] {fh - y - h, x, h, w};
      default -> new int[] {x, y, w, h};
    };
  }

  /** The camera's {left, top, right, bottom} in the screen's pixels (or those of the cutout simulated at the top), or null. */
  int[] cutout(Framework fw) {
    ArtCutout.Shape simulated = ArtCutout.of(fw.vm).shape(fw);
    if (simulated != null) return simulated.rects()[1];
    Layout l = layout(fw);
    return l == null ? null : l.cutout;
  }

  /** Safe insets {left, top, right, bottom} of the active skin's cutout, or the one simulated in its place; null if none. */
  int[] cutoutSafeInsets(Framework fw) {
    ArtCutout.Shape simulated = ArtCutout.of(fw.vm).shape(fw);
    if (simulated != null) return simulated.safe();
    Layout l = layout(fw);
    if (l == null || l.cutout == null) return null;
    int[] c = l.cutout;
    int w = l.screenW, h = l.screenH;
    double cx = (c[0] + c[2]) / 2.0, cy = (c[1] + c[3]) / 2.0;
    double[] dist = {cx, cy, w - cx, h - cy};
    int side = w < h ? (cy <= h - cy ? 1 : 3) : (cx <= w - cx ? 0 : 2);
    for (int i = 0; i < 4; i++) if (dist[i] < dist[side] - 1) side = i;
    return switch (side) {
      case 0 -> new int[] {c[2], 0, 0, 0};
      case 1 -> new int[] {0, c[3], 0, 0};
      case 2 -> new int[] {0, 0, w - c[0], 0};
      default -> new int[] {0, 0, 0, h - c[1]};
    };
  }

  static int cutoutTop(Framework fw) {
    int[] safe = of(fw.vm).cutoutSafeInsets(fw);
    return safe == null ? 0 : safe[1];
  }

  Obj cutoutObj(Framework fw) {
    Obj simulated = ArtCutout.of(fw.vm).object(fw);
    if (simulated != null) return simulated;
    int[] safe = cutoutSafeInsets(fw);
    if (safe == null) return null;
    Obj out = new Obj(WindowEdges.CUTOUT);
    out.fields = new HashMap<>();
    out.fields.put("safe", safe);
    int[][] rects = new int[4][];
    for (int i = 0; i < 4; i++) if (safe[i] > 0) rects[i] = cutout(fw);
    out.fields.put("rects", rects);
    return out;
  }

  Obj roundedCornerObj(Framework fw, int position) {
    if (position < 0 || position > 3) return null;
    Layout l = layout(fw);
    if (l == null || l.cornerRadius <= 0) return null;
    int r = l.cornerRadius, w = l.screenW, h = l.screenH;
    int cx = (position == 0 || position == 3) ? r : w - r;
    int cy = (position == 0 || position == 1) ? r : h - r;
    Obj out = new Obj(WindowEdges.CORNER);
    out.fields = new HashMap<>();
    out.fields.put("position", position);
    out.fields.put("radius", r);
    out.fields.put("cx", cx);
    out.fields.put("cy", cy);
    return out;
  }

  String describe(Framework fw) {
    Layout l = layout(fw);
    if (l == null) return "off";
    int[] c = l.cutout;
    return skin.name + ": frame " + l.outerW + "x" + l.outerH + " px (x" + String.format(Locale.ROOT, "%.3f", l.k) + ", "
        + l.quarterTurns * 90 + " deg), screen at " + l.screenX + "," + l.screenY + " " + l.screenW + "x" + l.screenH
        + ", corners " + l.cornerRadius + (mask != null ? ", mask" : "")
        + (c == null ? "" : ", cutout " + c[0] + "," + c[1] + "-" + c[2] + "," + c[3]);
  }

  /** Composites the rendered screen into the active skin's frame, or returns null when no skin is on. */
  BufferedImage composite(Framework fw, BufferedImage screen) throws IOException {
    Layout l = layout(fw);
    if (l == null || frame == null) return null;
    Data p = part(fw, skin);
    byte[] imgBytes;
    int turns;
    if (p != skin) {
      imgBytes = coverFrame;
      turns = l.quarterTurns;
    } else if (frameLand != null && l.quarterTurns % 2 == 1) {
      imgBytes = frameLand;
      turns = l.quarterTurns == 1 ? 0 : 2;
    } else {
      imgBytes = frame;
      turns = l.quarterTurns;
    }
    BufferedImage turned;
    if (cachedTurnedFrame != null && cachedImgBytes == imgBytes && cachedTurns == turns) {
      turned = cachedTurnedFrame;
    } else {
      BufferedImage frameImg = ImageIO.read(new ByteArrayInputStream(imgBytes));
      if (frameImg == null) return null;
      turned = turns == 0 ? frameImg : rotate(frameImg, turns);
      cachedImgBytes = imgBytes;
      cachedTurns = turns;
      cachedTurnedFrame = turned;
    }
    BufferedImage out = new BufferedImage(l.outerW, l.outerH, BufferedImage.TYPE_INT_ARGB);
    Graphics2D g = out.createGraphics();
    try {
      g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BILINEAR);
      g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
      Shape clip = l.cornerRadius > 0
          ? new RoundRectangle2D.Double(l.holeX, l.holeY, l.holeW, l.holeH, l.cornerRadius * 2.0, l.cornerRadius * 2.0)
          : new Rectangle(l.holeX, l.holeY, l.holeW, l.holeH);
      g.setClip(clip);
      g.setColor(Color.BLACK);
      g.fillRect(l.holeX, l.holeY, l.holeW, l.holeH);
      g.drawImage(screen, l.screenX, l.screenY, l.screenW, l.screenH, null);
      g.setClip(null);
      g.drawImage(turned, 0, 0, l.outerW, l.outerH, null);
    } finally {
      g.dispose();
    }
    return out;
  }

  private static BufferedImage rotate(BufferedImage src, int quarterTurns) {
    int q = quarterTurns & 3;
    if (q == 0) return src;
    int w = src.getWidth(), h = src.getHeight();
    int dw = (q % 2 == 1) ? h : w, dh = (q % 2 == 1) ? w : h;
    BufferedImage dst = new BufferedImage(dw, dh, BufferedImage.TYPE_INT_ARGB);
    Graphics2D g = dst.createGraphics();
    try {
      AffineTransform tx = new AffineTransform();
      switch (q) {
        case 1 -> { tx.translate(0, dh); tx.rotate(-Math.PI / 2); }
        case 2 -> { tx.translate(dw, dh); tx.rotate(Math.PI); }
        case 3 -> { tx.translate(dw, 0); tx.rotate(Math.PI / 2); }
      }
      g.drawImage(src, tx, null);
    } finally {
      g.dispose();
    }
    return dst;
  }
}
