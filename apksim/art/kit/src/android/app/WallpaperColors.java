package android.app;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.*;

/** Up to three main colors of a picture, and whether dark text or a dark theme goes with it. */
public final class WallpaperColors implements Parcelable {
  public static final int HINT_SUPPORTS_DARK_TEXT = 1, HINT_SUPPORTS_DARK_THEME = 2;
  public static final Creator<WallpaperColors> CREATOR = new Creator<WallpaperColors>() {
    @Override public WallpaperColors createFromParcel(Parcel in) { return new WallpaperColors(in); }
    @Override public WallpaperColors[] newArray(int n) { return new WallpaperColors[n]; }
  };
  private static final int SIDE = 112;
  private final Color[] main = new Color[3];
  private final int hints;

  public WallpaperColors(Color first, Color second, Color third) { this(first, second, third, light(first.toArgb()) < .3f ? HINT_SUPPORTS_DARK_THEME : 0); }
  public WallpaperColors(Color first, Color second, Color third, int hints) {
    if (first == null) throw new NullPointerException("Primary color should never be null.");
    main[0] = first;
    main[1] = second;
    main[2] = third;
    this.hints = hints;
  }
  public WallpaperColors(Parcel in) {
    int n = in.readInt();
    for (int i = 0; i < n; i++) main[i] = Color.valueOf(in.readInt());
    hints = in.readInt();
  }

  public static WallpaperColors fromDrawable(Drawable from) {
    if (from == null) throw new IllegalArgumentException("Drawable cannot be null");
    Rect before = from.copyBounds();
    int w = from.getIntrinsicWidth(), h = from.getIntrinsicHeight();
    if (w <= 0 || h <= 0) w = h = SIDE;
    float scale = Math.min(1, (float) Math.sqrt((double) SIDE * SIDE / ((double) w * h)));
    Bitmap small = Bitmap.createBitmap(Math.max(1, (int) (w * scale)), Math.max(1, (int) (h * scale)), Bitmap.Config.ARGB_8888);
    from.setBounds(0, 0, small.getWidth(), small.getHeight());
    from.draw(new Canvas(small));
    WallpaperColors out = fromBitmap(small);
    small.recycle();
    from.setBounds(before);
    return out;
  }

  /** Colors of nearly the same shade count as one, which is named by their average. */
  public static WallpaperColors fromBitmap(Bitmap from) {
    if (from == null) throw new IllegalArgumentException("Bitmap can't be null");
    float scale = Math.min(1, (float) Math.sqrt((double) SIDE * SIDE / ((double) from.getWidth() * from.getHeight())));
    Bitmap small = scale == 1 ? from : Bitmap.createScaledBitmap(from, Math.max(1, (int) (from.getWidth() * scale)), Math.max(1, (int) (from.getHeight() * scale)), true);
    int w = small.getWidth(), h = small.getHeight();
    int[] pixels = new int[w * h];
    small.getPixels(pixels, 0, w, 0, 0, w, h);
    Map<Integer, long[]> groups = new HashMap<>();
    double sum = 0;
    int dark = 0;
    for (int p : pixels) {
      long[] g = groups.computeIfAbsent((p >> 21 & 7) << 6 | (p >> 13 & 7) << 3 | p >> 5 & 7, k -> new long[4]);
      g[0]++;
      g[1] += p >> 16 & 255;
      g[2] += p >> 8 & 255;
      g[3] += p & 255;
      float l = light(p);
      sum += l;
      if (l < .45f && p >>> 24 != 0) dark++;
    }
    List<long[]> order = new ArrayList<>(groups.values());
    order.sort((a, b) -> Long.compare(b[0], a[0]));
    Color[] out = new Color[3];
    for (int i = 0; i < Math.min(3, order.size()); i++) {
      long[] g = order.get(i);
      if (i > 0 && g[0] < pixels.length * .05) break;
      out[i] = Color.valueOf(Color.rgb((int) (g[1] / g[0]), (int) (g[2] / g[0]), (int) (g[3] / g[0])));
    }
    double mean = sum / pixels.length;
    int hints = (mean > .7 && dark < pixels.length * .025 ? HINT_SUPPORTS_DARK_TEXT : 0) | (mean < .3 ? HINT_SUPPORTS_DARK_THEME : 0);
    if (small != from) small.recycle();
    return new WallpaperColors(out[0], out[1], out[2], hints);
  }

  /** Lightness, as in HSL. */
  private static float light(int c) {
    int r = Color.red(c), g = Color.green(c), b = Color.blue(c);
    return (Math.max(r, Math.max(g, b)) + Math.min(r, Math.min(g, b))) / 510f;
  }

  public Color getPrimaryColor() { return main[0]; }
  public Color getSecondaryColor() { return main[1]; }
  public Color getTertiaryColor() { return main[2]; }
  public int getColorHints() { return hints; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    int n = main[1] == null ? 1 : main[2] == null ? 2 : 3;
    out.writeInt(n);
    for (int i = 0; i < n; i++) out.writeInt(main[i].toArgb());
    out.writeInt(hints);
  }
  @Override public boolean equals(Object o) { return o instanceof WallpaperColors && Arrays.equals(main, ((WallpaperColors) o).main) && hints == ((WallpaperColors) o).hints; }
  @Override public int hashCode() { return 31 * Arrays.hashCode(main) + hints; }
  @Override public String toString() { return "[WallpaperColors: " + Arrays.toString(main) + " h: " + hints + "]"; }
}
