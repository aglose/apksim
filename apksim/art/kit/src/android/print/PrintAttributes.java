package android.print;

import android.content.pm.PackageManager;
import android.os.Parcel;
import android.os.Parcelable;
import java.util.Objects;

/** How a document is laid out on paper. Lengths are in thousandths of an inch. */
public final class PrintAttributes implements Parcelable {
  public static final int COLOR_MODE_COLOR = 2, COLOR_MODE_MONOCHROME = 1, DUPLEX_MODE_LONG_EDGE = 2, DUPLEX_MODE_NONE = 1, DUPLEX_MODE_SHORT_EDGE = 4;
  private MediaSize size;
  private Resolution resolution;
  private Margins margins;
  private int color, duplex;

  private PrintAttributes() {}
  public MediaSize getMediaSize() { return size; }
  public Resolution getResolution() { return resolution; }
  public Margins getMinMargins() { return margins; }
  public int getColorMode() { return color; }
  public int getDuplexMode() { return duplex; }
  @Override public boolean equals(Object o) { return o instanceof PrintAttributes p && Objects.equals(size, p.size) && Objects.equals(resolution, p.resolution) && Objects.equals(margins, p.margins) && color == p.color && duplex == p.duplex; }
  @Override public int hashCode() { return Objects.hash(color, duplex, margins, size, resolution); }
  @Override public String toString() { return "PrintAttributes{mediaSize: " + size + ", orientation: " + (size == null ? "null" : size.isPortrait() ? "portrait" : "landscape") + ", resolution: " + resolution + ", minMargins: " + margins + ", colorMode: " + color + ", duplexMode: " + duplex + "}"; }
  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeInt(size == null ? 0 : 1);
    if (size != null) { out.writeString(size.id); out.writeString(size.label); out.writeInt(size.width); out.writeInt(size.height); }
    out.writeInt(resolution == null ? 0 : 1);
    if (resolution != null) { out.writeString(resolution.id); out.writeString(resolution.label); out.writeInt(resolution.horizontal); out.writeInt(resolution.vertical); }
    out.writeInt(margins == null ? 0 : 1);
    if (margins != null) { out.writeInt(margins.left); out.writeInt(margins.top); out.writeInt(margins.right); out.writeInt(margins.bottom); }
    out.writeInt(color);
    out.writeInt(duplex);
  }
  public static final Parcelable.Creator<PrintAttributes> CREATOR = new Parcelable.Creator<>() {
    @Override public PrintAttributes createFromParcel(Parcel in) {
      PrintAttributes p = new PrintAttributes();
      if (in.readInt() != 0) p.size = new MediaSize(in.readString(), in.readString(), in.readInt(), in.readInt());
      if (in.readInt() != 0) p.resolution = new Resolution(in.readString(), in.readString(), in.readInt(), in.readInt());
      if (in.readInt() != 0) p.margins = new Margins(in.readInt(), in.readInt(), in.readInt(), in.readInt());
      p.color = in.readInt();
      p.duplex = in.readInt();
      return p;
    }
    @Override public PrintAttributes[] newArray(int size) { return new PrintAttributes[size]; }
  };

  public static final class Builder {
    private final PrintAttributes made = new PrintAttributes();
    public Builder setMediaSize(MediaSize mediaSize) { made.size = mediaSize; return this; }
    public Builder setResolution(Resolution resolution) { made.resolution = resolution; return this; }
    public Builder setMinMargins(Margins margins) { made.margins = margins; return this; }
    public Builder setColorMode(int colorMode) { if (colorMode != 1 && colorMode != 2) throw new IllegalArgumentException("invalid color mode: " + colorMode); made.color = colorMode; return this; }
    public Builder setDuplexMode(int duplexMode) { if (duplexMode != 1 && duplexMode != 2 && duplexMode != 4) throw new IllegalArgumentException("invalid duplex mode: " + duplexMode); made.duplex = duplexMode; return this; }
    public PrintAttributes build() { return made; }
  }

  public static final class Margins {
    public static final Margins NO_MARGINS = new Margins(0, 0, 0, 0);
    private final int left, top, right, bottom;
    public Margins(int leftMils, int topMils, int rightMils, int bottomMils) { left = leftMils; top = topMils; right = rightMils; bottom = bottomMils; }
    public int getLeftMils() { return left; }
    public int getTopMils() { return top; }
    public int getRightMils() { return right; }
    public int getBottomMils() { return bottom; }
    @Override public boolean equals(Object o) { return o instanceof Margins m && left == m.left && top == m.top && right == m.right && bottom == m.bottom; }
    @Override public int hashCode() { return Objects.hash(bottom, left, right, top); }
    @Override public String toString() { return "Margins{leftMils: " + left + ", topMils: " + top + ", rightMils: " + right + ", bottomMils: " + bottom + "}"; }
  }

  public static final class Resolution {
    private final String id, label;
    private final int horizontal, vertical;
    public Resolution(String id, String label, int horizontalDpi, int verticalDpi) {
      if (id == null || id.isEmpty()) throw new IllegalArgumentException("id cannot be empty.");
      if (label == null || label.isEmpty()) throw new IllegalArgumentException("label cannot be empty.");
      if (horizontalDpi <= 0) throw new IllegalArgumentException("horizontalDpi cannot be less than or equal to zero.");
      if (verticalDpi <= 0) throw new IllegalArgumentException("verticalDpi cannot be less than or equal to zero.");
      this.id = id;
      this.label = label;
      horizontal = horizontalDpi;
      vertical = verticalDpi;
    }
    public String getId() { return id; }
    public String getLabel() { return label; }
    public int getHorizontalDpi() { return horizontal; }
    public int getVerticalDpi() { return vertical; }
    @Override public boolean equals(Object o) { return o instanceof Resolution r && horizontal == r.horizontal && vertical == r.vertical; }
    @Override public int hashCode() { return Objects.hash(horizontal, vertical); }
    @Override public String toString() { return "Resolution{id: " + id + ", label: " + label + ", horizontalDpi: " + horizontal + ", verticalDpi: " + vertical + "}"; }
  }

  public static final class MediaSize {
    public static final MediaSize UNKNOWN_PORTRAIT = new MediaSize("UNKNOWN_PORTRAIT", "Unknown portrait", 1, Integer.MAX_VALUE);
    public static final MediaSize UNKNOWN_LANDSCAPE = new MediaSize("UNKNOWN_LANDSCAPE", "Unknown landscape", Integer.MAX_VALUE, 1);
    public static final MediaSize ISO_A0 = new MediaSize("ISO_A0", "ISO A0", 33110, 46810);
    public static final MediaSize ISO_A1 = new MediaSize("ISO_A1", "ISO A1", 23390, 33110);
    public static final MediaSize ISO_A2 = new MediaSize("ISO_A2", "ISO A2", 16540, 23390);
    public static final MediaSize ISO_A3 = new MediaSize("ISO_A3", "ISO A3", 11690, 16540);
    public static final MediaSize ISO_A4 = new MediaSize("ISO_A4", "ISO A4", 8270, 11690);
    public static final MediaSize ISO_A5 = new MediaSize("ISO_A5", "ISO A5", 5830, 8270);
    public static final MediaSize ISO_A6 = new MediaSize("ISO_A6", "ISO A6", 4130, 5830);
    public static final MediaSize ISO_A7 = new MediaSize("ISO_A7", "ISO A7", 2910, 4130);
    public static final MediaSize ISO_A8 = new MediaSize("ISO_A8", "ISO A8", 2050, 2910);
    public static final MediaSize ISO_A9 = new MediaSize("ISO_A9", "ISO A9", 1460, 2050);
    public static final MediaSize ISO_A10 = new MediaSize("ISO_A10", "ISO A10", 1020, 1460);
    public static final MediaSize ISO_B0 = new MediaSize("ISO_B0", "ISO B0", 39370, 55670);
    public static final MediaSize ISO_B1 = new MediaSize("ISO_B1", "ISO B1", 27830, 39370);
    public static final MediaSize ISO_B2 = new MediaSize("ISO_B2", "ISO B2", 19690, 27830);
    public static final MediaSize ISO_B3 = new MediaSize("ISO_B3", "ISO B3", 13900, 19690);
    public static final MediaSize ISO_B4 = new MediaSize("ISO_B4", "ISO B4", 9840, 13900);
    public static final MediaSize ISO_B5 = new MediaSize("ISO_B5", "ISO B5", 6930, 9840);
    public static final MediaSize ISO_B6 = new MediaSize("ISO_B6", "ISO B6", 4920, 6930);
    public static final MediaSize ISO_B7 = new MediaSize("ISO_B7", "ISO B7", 3460, 4920);
    public static final MediaSize ISO_B8 = new MediaSize("ISO_B8", "ISO B8", 2440, 3460);
    public static final MediaSize ISO_B9 = new MediaSize("ISO_B9", "ISO B9", 1730, 2440);
    public static final MediaSize ISO_B10 = new MediaSize("ISO_B10", "ISO B10", 1220, 1730);
    public static final MediaSize ISO_C0 = new MediaSize("ISO_C0", "ISO C0", 36100, 51060);
    public static final MediaSize ISO_C1 = new MediaSize("ISO_C1", "ISO C1", 25510, 36100);
    public static final MediaSize ISO_C2 = new MediaSize("ISO_C2", "ISO C2", 18030, 25510);
    public static final MediaSize ISO_C3 = new MediaSize("ISO_C3", "ISO C3", 12760, 18030);
    public static final MediaSize ISO_C4 = new MediaSize("ISO_C4", "ISO C4", 9020, 12760);
    public static final MediaSize ISO_C5 = new MediaSize("ISO_C5", "ISO C5", 6380, 9020);
    public static final MediaSize ISO_C6 = new MediaSize("ISO_C6", "ISO C6", 4490, 6380);
    public static final MediaSize ISO_C7 = new MediaSize("ISO_C7", "ISO C7", 3190, 4490);
    public static final MediaSize ISO_C8 = new MediaSize("ISO_C8", "ISO C8", 2240, 3190);
    public static final MediaSize ISO_C9 = new MediaSize("ISO_C9", "ISO C9", 1570, 2240);
    public static final MediaSize ISO_C10 = new MediaSize("ISO_C10", "ISO C10", 1100, 1570);
    public static final MediaSize NA_LETTER = new MediaSize("NA_LETTER", "Letter", 8500, 11000);
    public static final MediaSize NA_GOVT_LETTER = new MediaSize("NA_GOVT_LETTER", "Government Letter", 8000, 10500);
    public static final MediaSize NA_LEGAL = new MediaSize("NA_LEGAL", "Legal", 8500, 14000);
    public static final MediaSize NA_JUNIOR_LEGAL = new MediaSize("NA_JUNIOR_LEGAL", "Junior Legal", 8000, 5000);
    public static final MediaSize NA_LEDGER = new MediaSize("NA_LEDGER", "Ledger", 17000, 11000);
    public static final MediaSize NA_TABLOID = new MediaSize("NA_TABLOID", "Tabloid", 11000, 17000);
    public static final MediaSize NA_INDEX_3X5 = new MediaSize("NA_INDEX_3X5", "Index Card 3x5", 3000, 5000);
    public static final MediaSize NA_INDEX_4X6 = new MediaSize("NA_INDEX_4X6", "Index Card 4x6", 4000, 6000);
    public static final MediaSize NA_INDEX_5X8 = new MediaSize("NA_INDEX_5X8", "Index Card 5x8", 5000, 8000);
    public static final MediaSize NA_MONARCH = new MediaSize("NA_MONARCH", "Monarch", 7250, 10500);
    public static final MediaSize NA_QUARTO = new MediaSize("NA_QUARTO", "Quarto", 8000, 10000);
    public static final MediaSize NA_FOOLSCAP = new MediaSize("NA_FOOLSCAP", "Foolscap", 8000, 13000);
    private final String id, label;
    private final int width, height;
    public MediaSize(String id, String label, int widthMils, int heightMils) {
      if (id == null || id.isEmpty()) throw new IllegalArgumentException("id cannot be empty.");
      if (label == null || label.isEmpty()) throw new IllegalArgumentException("label cannot be empty.");
      if (widthMils <= 0) throw new IllegalArgumentException("widthMils cannot be less than or equal to zero.");
      if (heightMils <= 0) throw new IllegalArgumentException("heightMils cannot be less than or equal to zero.");
      this.id = id;
      this.label = label;
      width = widthMils;
      height = heightMils;
    }
    public String getId() { return id; }
    public String getLabel(PackageManager packageManager) { return label; }
    public int getWidthMils() { return width; }
    public int getHeightMils() { return height; }
    public boolean isPortrait() { return height >= width; }
    public MediaSize asPortrait() { return isPortrait() ? this : new MediaSize(id, label, height, width); }
    public MediaSize asLandscape() { return isPortrait() ? new MediaSize(id, label, height, width) : this; }
    @Override public boolean equals(Object o) { return o instanceof MediaSize m && width == m.width && height == m.height; }
    @Override public int hashCode() { return Objects.hash(width, height); }
    @Override public String toString() { return "MediaSize{id: " + id + ", label: " + label + ", packageName: null, heightMils: " + height + ", widthMils: " + width + ", labelResId: 0}"; }
  }
}
