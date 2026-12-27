package dev.apksim;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import java.nio.ByteBuffer;
import java.time.LocalTime;

/**
 * The system bars drawn into the frames of a stream that asked for them (`stream ... bars`: apksim serve and beam, whose
 * tab shows the frames and nothing over them). What the Mac window draws as layers over the app's pixels
 * (native/simwindow.m, "system bars"), at the same places in dp: the clock, Wi-Fi and battery, and the gesture handle or
 * the Back, Home and Recents buttons. `shot` and the app's own pixels do not have them, as in the window.
 *
 * <p>Each bar is a strip of premultiplied pixels, drawn here on the main thread when it changes and laid over each
 * frame by FrameStream's encoder.
 */
final class StreamBars {
  private StreamBars() {}

  /** For a width x height display: the strip along its top and the one along its bottom (null: that bar is not drawn). */
  record Overlay(int width, int height, byte[] top, byte[] bottom) {}

  private static volatile String drawnKey;  // what the overlay was drawn for (null: draw it again)

  /** A stream with bars joined: the next update draws them, even if nothing changed since the last one. */
  static void invalidate() {
    drawnKey = null;
  }

  /** statusPx and navPx as SystemBars.drawn gives them (0: not drawn). Main thread. */
  static void update(int statusPx, int navPx, boolean darkStatus, boolean darkNav, boolean buttons, int width, int height,
      float density, int cutoutLeftPx, int cutoutRightPx) {
    LocalTime now = LocalTime.now(java.util.TimeZone.getDefault().toZoneId());
    String clock = now.getHour() + (now.getMinute() < 10 ? ":0" : ":") + now.getMinute();
    String key = statusPx + " " + navPx + " " + darkStatus + " " + darkNav + " " + buttons + " " + width + " " + height
        + " " + density + " " + cutoutLeftPx + " " + cutoutRightPx + " " + (statusPx > 0 ? clock : "");
    if (key.equals(drawnKey)) return;
    drawnKey = key;
    byte[] top = null;
    byte[] bottom = null;
    if (statusPx > 0 && statusPx <= height) {
      top = strip(width, statusPx, density,
          c -> status(c, width / density, statusPx / density, darkStatus, clock, cutoutLeftPx / density, cutoutRightPx / density));
    }
    if (navPx > 0 && navPx <= height) {
      bottom = strip(width, navPx, density, c -> nav(c, width / density, navPx / density, darkNav, buttons));
    }
    Overlay overlay = new Overlay(width, height, top, bottom);
    SimWindow.desktopBars(overlay);
    FrameStream.setBars(overlay);
  }

  /** Left edge of the clock in dp (occupies 16..56 dp, shifted 8 dp past an overlapping cutout). */
  static float clockLeft(float cutoutLeft, float cutoutRight) {
    return cutoutRight > cutoutLeft && cutoutLeft < 56 ? Math.max(16, cutoutRight + 8) : 16;
  }

  /** Right edge of Wi-Fi and battery in dp (occupies w-60..w-16 dp, shifted 8 dp left of an overlapping cutout). */
  static float iconsRight(float w, float clockLeft, float cutoutLeft, float cutoutRight) {
    float right = w - 16;
    if (cutoutRight > cutoutLeft && cutoutLeft < right && cutoutRight > w - 60) {
      right = Math.min(right, Math.max(clockLeft + 40 + 44, cutoutLeft - 8));
    }
    return right;
  }

  /** A transparent strip drawn on in dp, as BGRA bytes (what an ARGB_8888 bitmap holds, and the stream's frames). */
  private static byte[] strip(int width, int height, float density, java.util.function.Consumer<Canvas> draw) {
    Bitmap b = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
    try {
      Canvas c = new Canvas(b);
      c.scale(density, density);
      draw.accept(c);
      byte[] pixels = new byte[width * height * 4];
      b.copyPixelsToBuffer(ByteBuffer.wrap(pixels));
      return pixels;
    } finally {
      b.recycle();
    }
  }

  /** The status bar, w x h dp: the clock at the left, Wi-Fi and battery at the right. */
  private static void status(Canvas c, float w, float h, boolean dark, String clock, float cutoutLeft, float cutoutRight) {
    float clockLeft = clockLeft(cutoutLeft, cutoutRight);
    float iconsRight = iconsRight(w, clockLeft, cutoutLeft, cutoutRight);
    int color = dark ? 0xFF1A1A1A : 0xFFFFFFFF;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setColor(color);
    p.setTextSize(12);
    p.setTypeface(android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.NORMAL));
    p.setFontFeatureSettings("tnum");
    Paint.FontMetrics m = p.getFontMetrics();
    c.drawText(clock, clockLeft, h / 2 - (m.ascent + m.descent) / 2, p);

    // Wi-Fi: a fan of two arcs and a dot, 15 x 11 dp.
    float x = iconsRight - 24 - 20 + 7.5f, y = h / 2 + 4.5f;
    Path fan = new Path();
    fan.moveTo(x, y);
    fan.arcTo(new RectF(x - 3.5f, y - 3.5f, x + 3.5f, y + 3.5f), 225, 90);
    fan.close();
    c.drawPath(fan, p);
    p.setStyle(Paint.Style.STROKE);
    p.setStrokeWidth(1.8f);
    for (float r : new float[] {5.8f, 9f}) c.drawArc(new RectF(x - r, y - r, x + r, y + r), 225, 90, false, p);

    // Battery, full: an outline, its charge and the nub.
    float left = iconsRight - 24 + 1, t = h / 2 - 5;
    p.setStrokeWidth(1);
    c.drawRoundRect(new RectF(left, t, left + 20, t + 10), 2.5f, 2.5f, p);
    p.setStyle(Paint.Style.FILL);
    c.drawRoundRect(new RectF(left + 2, t + 2, left + 18, t + 8), 1, 1, p);
    c.drawRoundRect(new RectF(left + 21, t + 3, left + 23, t + 7), 1, 1, p);
  }

  /** The navigation bar, w x h dp: the gesture handle, or Back, Home and Recents centred at 0.3, 0.5 and 0.7 of w. */
  private static void nav(Canvas c, float w, float h, boolean dark, boolean buttons) {
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    if (!buttons) {
      p.setColor(dark ? 0xBF000000 : 0xD9FFFFFF);
      c.drawRoundRect(new RectF((w - 108) / 2, h / 2 - 2, (w + 108) / 2, h / 2 + 2), 2, 2, p);
      return;
    }
    p.setColor(dark ? 0xD91A1A1A : 0xE6FFFFFF);
    p.setStyle(Paint.Style.STROKE);
    p.setStrokeWidth(1.8f);
    p.setStrokeJoin(Paint.Join.ROUND);
    float s = 24, y = h / 2;
    float x = w * 0.3f;
    Path back = new Path();
    back.moveTo(x - s * 0.24f, y);
    back.lineTo(x + s * 0.18f, y - s * 0.25f);
    back.lineTo(x + s * 0.18f, y + s * 0.25f);
    back.close();
    c.drawPath(back, p);
    c.drawCircle(w * 0.5f, y, s * 0.25f, p);
    x = w * 0.7f;
    c.drawRoundRect(new RectF(x - s * 0.21f, y - s * 0.21f, x + s * 0.21f, y + s * 0.21f), s * 0.05f, s * 0.05f, p);
  }

  /** Lays a strip of premultiplied pixels over the opaque frame's bytes from offset. */
  static void blend(byte[] frame, int offset, byte[] strip) {
    for (int i = 0; i < strip.length; i += 4) {
      int a = strip[i + 3] & 0xFF;
      if (a == 0) continue;
      for (int k = 0; k < 3; k++) {
        int under = frame[offset + i + k] & 0xFF;
        frame[offset + i + k] = (byte) Math.min(255, (strip[i + k] & 0xFF) + (under * (255 - a) + 127) / 255);
      }
    }
  }
}
