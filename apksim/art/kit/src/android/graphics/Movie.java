package android.graphics;

import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;

/** An animated GIF that shows the frame of a time the app names. */
public class Movie {
  private final Bitmap[] frames;
  private final int[] until; // the time at which each frame ends
  private int at;

  private Movie(Bitmap[] frames, int[] until) { this.frames = frames; this.until = until; }

  /** Its frames as Bitmaps and, last, an int[] with their durations. Null for what is no GIF. */
  private static native Object[] open(byte[] gif);

  public static Movie decodeByteArray(byte[] data, int offset, int length) {
    if ((offset | length) < 0 || offset + length > data.length) throw new ArrayIndexOutOfBoundsException();
    byte[] own = new byte[length];
    System.arraycopy(data, offset, own, 0, length);
    Object[] parts = open(own);
    if (parts == null) return null;
    int[] until = (int[]) parts[parts.length - 1];
    Bitmap[] frames = new Bitmap[until.length];
    for (int i = 0, t = 0; i < frames.length; i++) {
      frames[i] = (Bitmap) parts[i];
      until[i] = t += until[i];
    }
    return new Movie(frames, until);
  }
  public static Movie decodeStream(InputStream in) {
    if (in == null) return null;
    ByteArrayOutputStream all = new ByteArrayOutputStream();
    byte[] part = new byte[16384];
    try { for (int n; (n = in.read(part)) > 0;) all.write(part, 0, n); } catch (IOException e) { return null; }
    return decodeByteArray(all.toByteArray(), 0, all.size());
  }
  public static Movie decodeFile(String path) {
    try (InputStream in = new FileInputStream(path)) { return decodeStream(in); } catch (IOException e) { return null; }
  }

  public int width() { return frames[0].getWidth(); }
  public int height() { return frames[0].getHeight(); }
  public boolean isOpaque() { return !frames[0].hasAlpha(); }
  public int duration() { return until[until.length - 1]; }
  /** Whether another frame shows now. */
  public boolean setTime(int time) {
    int i = 0;
    while (i < until.length - 1 && until[i] <= time) i++;
    boolean other = i != at;
    at = i;
    return other;
  }
  public void draw(Canvas canvas, float x, float y) { draw(canvas, x, y, null); }
  public void draw(Canvas canvas, float x, float y, Paint paint) { canvas.drawBitmap(frames[at], x, y, paint); }
}
