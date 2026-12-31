package android.util;

import android.os.Parcel;
import android.os.Parcelable;

public final class SizeF implements Parcelable {
  public static final Parcelable.Creator<SizeF> CREATOR = new Parcelable.Creator<SizeF>() {
    @Override public SizeF createFromParcel(Parcel in) { return new SizeF(in.readFloat(), in.readFloat()); }
    @Override public SizeF[] newArray(int size) { return new SizeF[size]; }
  };

  private final float width, height;
  public SizeF(float width, float height) {
    if (Float.isNaN(width) || Float.isInfinite(width) || Float.isNaN(height) || Float.isInfinite(height))
      throw new IllegalArgumentException("width and height must be finite");
    this.width = width;
    this.height = height;
  }
  public float getWidth() { return width; }
  public float getHeight() { return height; }
  @Override public boolean equals(Object o) { return o instanceof SizeF && ((SizeF) o).width == width && ((SizeF) o).height == height; }
  @Override public int hashCode() { return Float.floatToIntBits(width) ^ Float.floatToIntBits(height); }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeFloat(width); out.writeFloat(height); }
  @Override public String toString() { return width + "x" + height; }
  public static SizeF parseSizeF(String text) {
    int at = text.indexOf('*');
    if (at < 0) at = text.indexOf('x');
    if (at < 0) throw new NumberFormatException("Invalid SizeF: \"" + text + "\"");
    return new SizeF(Float.parseFloat(text.substring(0, at)), Float.parseFloat(text.substring(at + 1)));
  }
}
