package android.view;

import android.graphics.Path;
import android.os.Parcel;
import android.os.Parcelable;

/** The outline of the screen: a plain rectangle, without round corners. */
public final class DisplayShape implements Parcelable {
  private final int width, height;
  DisplayShape(int width, int height) { this.width = width; this.height = height; }

  public Path getPath() {
    Path path = new Path();
    path.addRect(0, 0, width, height, Path.Direction.CW);
    return path;
  }
  @Override public boolean equals(Object o) { return o instanceof DisplayShape && ((DisplayShape) o).width == width && ((DisplayShape) o).height == height; }
  @Override public int hashCode() { return 31 * width + height; }
  @Override public String toString() { return "DisplayShape{ displayWidth=" + width + ", displayHeight=" + height + " }"; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) { out.writeInt(width); out.writeInt(height); }
  public static final Parcelable.Creator<DisplayShape> CREATOR = new Parcelable.Creator<DisplayShape>() {
    @Override public DisplayShape createFromParcel(Parcel in) { return new DisplayShape(in.readInt(), in.readInt()); }
    @Override public DisplayShape[] newArray(int size) { return new DisplayShape[size]; }
  };
}
