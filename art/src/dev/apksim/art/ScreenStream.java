package dev.apksim.art;

import dev.apksim.FrameStream;
import dev.apksim.SharedSurface;
import dev.apksim.video.ScreenEncoder;
import dev.apksim.video.VideoEncoder;
import java.awt.*;
import java.awt.geom.*;
import java.awt.image.*;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.time.LocalTime;
import java.util.concurrent.atomic.AtomicBoolean;
import javax.imageio.*;
import javax.imageio.stream.MemoryCacheImageOutputStream;

/**
 * The control command `stream` (apksim serve, beam): the default engine's {@link FrameStream} over this engine's frames,
 * with the system bars that a tab, which shows the frames and nothing over them, cannot draw itself. A restart of the
 * app keeps the connection.
 */
final class ScreenStream implements FrameStream.Engine {
  private static final long BAR_CHECK_MS = 50;
  private final Control control;
  private volatile boolean round;
  private final AtomicBoolean wanted = new AtomicBoolean();
  private volatile String drawn; // what the bars were last drawn for
  private long checked;
  private ByteBuffer surface;

  ScreenStream(Control control) {
    this.control = control;
    FrameStream.engine = this;
  }

  // ---- on the main thread ----

  /** After a turn of the main loop: the screen, if it changed or somebody new needs it. */
  void turn(Framework fw, boolean changed) {
    boolean shared = SharedSurface.active();
    if (!shared) surface = null;
    if (!FrameStream.active() && !shared) return;
    round = fw.profile.watch();
    boolean away = fw.behind.away && !fw.launcher.isShown();
    FrameStream.hidden(away);
    boolean send = wanted.getAndSet(false) || changed;
    long now = System.nanoTime() / 1_000_000;
    if (FrameStream.drawsBars() && (send || now - checked >= BAR_CHECK_MS)) {
      checked = now;
      bars(fw, away);
    }
    if (!send || shared && (away || fw.stack.isEmpty()) && !FrameStream.active()) return;
    BufferedImage image = away ? behind(fw) : fw.render();
    try {
      int[] pixels = ((DataBufferInt) image.getRaster().getDataBuffer()).getData();
      if (shared && !away && !fw.stack.isEmpty()) {
        int count = image.getWidth() * image.getHeight();
        if (surface == null || surface.capacity() != count * 4)
          surface = ByteBuffer.allocateDirect(count * 4).order(ByteOrder.LITTLE_ENDIAN);
        surface.asIntBuffer().put(pixels, 0, count);
        SharedSurface.frame(surface, image.getWidth(), image.getHeight());
      }
      if (!FrameStream.active()) return;
      if (away) FrameStream.placeholder(pixels, image.getWidth(), image.getHeight());
      else FrameStream.frame(pixels, image.getWidth(), image.getHeight());
    } finally { Scratch.done(image); }
  }

  /** How long the main loop may wait: the clock in the status bar goes on over a still screen. */
  static long limit(long nanos) {
    return FrameStream.drawsBars() ? Math.min(nanos, 1_000_000_000L) : nanos;
  }

  static String sysbars(Framework fw) {
    boolean away = fw.behind.away;
    Win top = away ? null : fw.windows.top();
    ArtSystemBars sys = ArtSystemBars.of(fw.vm);
    int ui = top == null ? 0 : top.root.systemUi(), light = top == null ? 0 : top.appearance;
    return "status=" + (top != null && top.statusHidden() ? 0 : sys.statusPx(fw))
        + " nav=" + (top != null && top.navHidden() ? 0 : sys.navPx(fw))
        + " darkStatus=" + ((light & 8) != 0 || (ui & 0x2000) != 0 ? 1 : 0)
        + " darkNav=" + ((light & 16) != 0 || (ui & 0x10) != 0 ? 1 : 0)
        + " hidden=" + (!away ? "none" : fw.behind.locked ? "lock" : "home");
  }

  private void bars(Framework fw, boolean away) {
    ArtSystemBars sys = ArtSystemBars.of(fw.vm);
    Win top = away || fw.launcher.isShown() ? null : fw.windows.top();
    int status = top != null && top.statusHidden() ? 0 : sys.statusPx(fw), nav = top != null && top.navHidden() ? 0 : sys.navPx(fw);
    int ui = top == null ? 0 : top.root.systemUi(), light = top == null ? 0 : top.appearance;
    boolean darkStatus = (light & 8) != 0 || (ui & 0x2000) != 0, darkNav = (light & 16) != 0 || (ui & 0x10) != 0;
    boolean buttons = sys.navButtons(fw);
    int[] cutout = ArtSkin.of(fw.vm).cutout(fw);
    boolean beside = cutout != null && cutout[1] < status;
    float density = fw.dpi / 160f, left = beside ? cutout[0] / density : 0, right = beside ? cutout[2] / density : 0;
    LocalTime now = LocalTime.now(java.util.TimeZone.getDefault().toZoneId());
    String clock = now.getHour() + (now.getMinute() < 10 ? ":0" : ":") + now.getMinute();
    String key = status + " " + nav + " " + darkStatus + " " + darkNav + " " + buttons + " " + fw.width + " " + fw.height + " " + density
        + " " + left + " " + right + " " + (status > 0 ? clock : "");
    if (key.equals(drawn)) return;
    drawn = key;
    float w = fw.width / density;
    byte[] over = status == 0 || status > fw.height ? null
        : strip(fw.width, status, density, g -> status(g, w, status / density, darkStatus, clock, left, right));
    byte[] under = nav == 0 || nav > fw.height ? null : strip(fw.width, nav, density, g -> nav(g, w, nav / density, darkNav, buttons));
    FrameStream.setBars(new FrameStream.Overlay(fw.width, fw.height, over, under));
  }

  /** What a line from the tab asks for: a press on what stands for a hidden app, or on a button of the bar. */
  String input(Framework fw, String line) {
    if (!line.startsWith("touch ") || !FrameStream.active()) return line;
    String[] a = line.split("\\s+");
    if (a.length == 2 && a[1].equals("cancel")) {
      if (button == null) return line;
      cancelInput();
      return "ping";
    }
    if (a.length < 4) return line;
    if (fw.behind.away && !fw.launcher.isShown()) {
      button = ""; // the rest of this touch is nobody's
      buttonId = -1;
      return a[1].equals("down") ? "resume" : "ping";
    }
    // A further finger is never a press on a button, and one beside a press is not the app's.
    if (a[1].equals("second-down") || a[1].equals("second-up") || a[1].equals("move") && a[2].equals("id"))
      return button != null ? "ping" : line;
    try {
      float x = Float.parseFloat(a[2]), y = Float.parseFloat(a[3]);
      boolean down = a[1].equals("down"), named = a.length > 4 && (down || a[1].equals("up"));
      int id = named ? Integer.parseInt(a[4]) : 0;
      // The app's side answers for a wrong line.
      if (!Float.isFinite(x) || !Float.isFinite(y) || named && (a.length > 5 || id < 0 || id > 31) || a[1].equals("cancel") && a.length > 4) return line;
      if (named && !down && button != null && buttonId >= 0 && id != buttonId) return "ping"; // not the finger on the button
      String at = button(fw, a[1], x, y);
      if (down) buttonId = button == null ? -1 : id;
      return at == null ? line : at.isEmpty() ? "ping" : at;
    } catch (NumberFormatException bad) { return line; }
  }

  void cancelInput() {
    button = null;
    buttonId = -1;
  }

  private String button; // that the finger went down on, "" beside them
  private int buttonId = -1; // that finger's pointer id, -1 for any

  /**
   * A touch on the three buttons, where the frames show them, is not the app's: what to do instead, "" for nothing, or
   * null for the app's own touch.
   */
  String button(Framework fw, String action, float x, float y) {
    boolean down = action.equals("down");
    if (down) button = null;
    if (down ? !FrameStream.drawsBars() : button == null) return null;
    ArtSystemBars sys = ArtSystemBars.of(fw.vm);
    int nav = sys.navPx(fw);
    if (down) {
      Win top = fw.windows.top();
      if (!sys.navButtons(fw) || y < fw.height - nav || top != null && top.navHidden()) return null;
      button = at(x / fw.width);
      return "";
    }
    String was = button;
    if (action.equals("up") || action.equals("cancel")) cancelInput();
    return action.equals("up") && at(x / fw.width).equals(was) && y >= fw.height - nav * 2 ? was : "";
  }

  /** Centred at 0.3, 0.5 and 0.7 of the width, each 0.2 wide. There is no overview here. */
  private static String at(float x) { return x < 0.2f || x > 0.8f ? "" : x < 0.4f ? "back" : x < 0.6f ? "home" : ""; }

  // ---- pictures ----

  private static final int[] BGRA = {0xff0000, 0xff00, 0xff, 0xff000000};

  private static byte[] strip(int width, int height, float density, java.util.function.Consumer<Graphics2D> draw) {
    int[] pixels = new int[width * height];
    Graphics2D g = Scratch.over(pixels, width, height).createGraphics();
    smooth(g);
    g.scale(density, density);
    draw.accept(g);
    g.dispose();
    byte[] out = new byte[pixels.length * 4];
    ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().put(pixels);
    return out;
  }

  private static void smooth(Graphics2D g) {
    g.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
    g.setRenderingHint(RenderingHints.KEY_TEXT_ANTIALIASING, RenderingHints.VALUE_TEXT_ANTIALIAS_ON);
    g.setRenderingHint(RenderingHints.KEY_STROKE_CONTROL, RenderingHints.VALUE_STROKE_PURE);
  }

  /** In dp, as the default engine draws them (StreamBars): the clock on the left, Wi-Fi and battery on the right. */
  private static void status(Graphics2D g, float w, float h, boolean dark, String clock, float cutLeft, float cutRight) {
    boolean cut = cutRight > cutLeft;
    float at = cut && cutLeft < 56 ? Math.max(16, cutRight + 8) : 16, end = w - 16;
    if (cut && cutLeft < end && cutRight > w - 60) end = Math.min(end, Math.max(at + 84, cutLeft - 8));
    g.setColor(new Color(dark ? 0x1A1A1A : 0xFFFFFF));
    g.setFont(new Font(Font.SANS_SERIF, Font.BOLD, 12));
    FontMetrics m = g.getFontMetrics();
    g.drawString(clock, at, h / 2 + (m.getAscent() - m.getDescent()) / 2f);
    float x = end - 36.5f, y = h / 2 + 4.5f;
    g.fill(new Arc2D.Float(x - 3.5f, y - 3.5f, 7, 7, 45, 90, Arc2D.PIE));
    g.setStroke(new BasicStroke(1.8f, BasicStroke.CAP_BUTT, BasicStroke.JOIN_MITER));
    for (float r : new float[]{5.8f, 9}) g.draw(new Arc2D.Float(x - r, y - r, 2 * r, 2 * r, 45, 90, Arc2D.OPEN));
    float left = end - 23, top = h / 2 - 5;
    g.setStroke(new BasicStroke(1));
    g.draw(new RoundRectangle2D.Float(left, top, 20, 10, 5, 5));
    g.fill(new RoundRectangle2D.Float(left + 2, top + 2, 16, 6, 2, 2));
    g.fill(new RoundRectangle2D.Float(left + 21, top + 3, 2, 4, 2, 2));
  }

  private static void nav(Graphics2D g, float w, float h, boolean dark, boolean buttons) {
    if (!buttons) {
      g.setColor(new Color(dark ? 0xBF000000 : 0xD9FFFFFF, true));
      g.fill(new RoundRectangle2D.Float((w - 108) / 2, h / 2 - 2, 108, 4, 4, 4));
      return;
    }
    g.setColor(new Color(dark ? 0xD91A1A1A : 0xE6FFFFFF, true));
    g.setStroke(new BasicStroke(1.8f, BasicStroke.CAP_BUTT, BasicStroke.JOIN_ROUND));
    float x = w * 0.3f, y = h / 2;
    Path2D back = new Path2D.Float();
    back.moveTo(x - 5.76f, y);
    back.lineTo(x + 4.32f, y - 6);
    back.lineTo(x + 4.32f, y + 6);
    back.closePath();
    g.draw(back);
    g.draw(new Ellipse2D.Float(w * 0.5f - 6, y - 6, 12, 12));
    g.draw(new RoundRectangle2D.Float(w * 0.7f - 5.04f, y - 5.04f, 10.08f, 10.08f, 2.4f, 2.4f));
  }

  /** Where the app went. A touch brings it back. */
  private static BufferedImage behind(Framework fw) {
    BufferedImage image = Scratch.image(fw.width, fw.height);
    Graphics2D g = image.createGraphics();
    smooth(g);
    boolean lock = fw.behind.locked;
    g.setColor(lock ? Color.BLACK : new Color(28, 32, 38));
    g.fillRect(0, 0, fw.width, fw.height);
    float d = fw.dpi / 160f;
    LocalTime now = LocalTime.now(java.util.TimeZone.getDefault().toZoneId());
    g.setColor(Color.WHITE);
    line(g, lock ? String.format(java.util.Locale.ROOT, "%tR", now) : fw.launcher.appLabel(), (lock ? 48 : 14) * d, fw.width,
        lock ? fw.height / 4f : fw.height / 3f + 56 * d);
    g.setColor(new Color(255, 255, 255, 150));
    line(g, lock ? "Click to unlock" : "Click to return to the app", 12 * d, fw.width, fw.height - 64 * d);
    g.dispose();
    return image;
  }

  private static void line(Graphics2D g, String text, float size, int width, float y) {
    g.setFont(new Font(Font.SANS_SERIF, Font.PLAIN, 1).deriveFont(size));
    g.drawString(text, (width - g.getFontMetrics().stringWidth(text)) / 2f, y);
  }

  // ---- for FrameStream, on its threads ----

  @Override public boolean works(String codec) { return codec.equals("h264") && ScreenEncoder.works(); }
  @Override public VideoEncoder open(String codec, int w, int h, int kbps) {
    return codec.equals("h264") ? ScreenEncoder.open(w, h, kbps) : null;
  }
  @Override public boolean round() { return round; }
  @Override public void redraw() {
    wanted.set(true);
    control.requests.offer(new Control.Request(null)); // a full queue wakes the main thread already
  }
  @Override public void streaming(boolean now) {}
  @Override public void barsWanted() { drawn = null; }

  private static BufferedImage opaque(int[] pixels, int w, int h) {
    int[] masks = {BGRA[0], BGRA[1], BGRA[2]};
    return new BufferedImage(new DirectColorModel(24, masks[0], masks[1], masks[2]),
        Raster.createPackedRaster(new DataBufferInt(pixels, w * h), w, h, w, masks, null), false, null);
  }

  private static void encode(ImageWriter writer, ImageWriteParam how, byte[] bgra, int[] pixels, int w, int h, OutputStream out) throws IOException {
    ByteBuffer.wrap(bgra).order(ByteOrder.LITTLE_ENDIAN).asIntBuffer().get(pixels, 0, w * h);
    try (var to = new MemoryCacheImageOutputStream(out)) {
      writer.setOutput(to);
      writer.write(null, new IIOImage(opaque(pixels, w, h), null, null), how);
    } finally { writer.setOutput(null); }
  }

  @Override public FrameStream.Pictures pictures() {
    ImageWriter writer = ImageIO.getImageWritersByFormatName("jpeg").next();
    ImageWriteParam how = writer.getDefaultWriteParam();
    how.setCompressionMode(ImageWriteParam.MODE_EXPLICIT);
    return new FrameStream.Pictures() {
      private int[] pixels = {};
      @Override public void jpeg(byte[] bgra, int w, int h, int quality, OutputStream out) throws IOException {
        if (pixels.length < w * h) pixels = new int[w * h];
        how.setCompressionQuality(quality / 100f);
        encode(writer, how, bgra, pixels, w, h, out);
      }
      @Override public void close() { writer.dispose(); }
    };
  }

  @Override public void png(byte[] bgra, int w, int h, OutputStream out) throws IOException {
    ImageWriter writer = ImageIO.getImageWritersByFormatName("png").next();
    try { encode(writer, null, bgra, new int[w * h], w, h, out); }
    finally { writer.dispose(); }
  }
}
