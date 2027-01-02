package android.media;

import android.os.Parcel;
import android.os.Parcelable;
import android.util.AttributeSet;
import android.util.Log;
import android.util.Xml;
import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import org.xmlpull.v1.XmlPullParser;
import org.xmlpull.v1.XmlPullParserException;

/** The video types that an app says it can play. */
public final class ApplicationMediaCapabilities implements Parcelable {
  private static final String[] HDR = {MediaFeature.HdrType.HDR10, MediaFeature.HdrType.HDR10_PLUS, MediaFeature.HdrType.DOLBY_VISION, MediaFeature.HdrType.HLG};
  private final Set<String> video, noVideo, hdr, noHdr;

  private ApplicationMediaCapabilities(Set<String> video, Set<String> noVideo, Set<String> hdr, Set<String> noHdr) {
    this.video = new LinkedHashSet<>(video);
    this.noVideo = new LinkedHashSet<>(noVideo);
    this.hdr = new LinkedHashSet<>(hdr);
    this.noHdr = new LinkedHashSet<>(noHdr);
  }

  private static boolean has(Set<String> all, String type) {
    for (String each : all) if (each.equalsIgnoreCase(type)) return true;
    return false;
  }
  public boolean isVideoMimeTypeSupported(String type) { return has(video, type); }
  public boolean isHdrTypeSupported(String type) { return has(hdr, type); }
  public boolean isFormatSpecified(String type) { return has(video, type) || has(noVideo, type) || has(hdr, type) || has(noHdr, type); }
  public List<String> getSupportedVideoMimeTypes() { return new ArrayList<>(video); }
  public List<String> getUnsupportedVideoMimeTypes() { return new ArrayList<>(noVideo); }
  public List<String> getSupportedHdrTypes() { return new ArrayList<>(hdr); }
  public List<String> getUnsupportedHdrTypes() { return new ArrayList<>(noHdr); }

  /** Reads a media-capabilities file, as res/xml has it: a format element for each video type or kind of HDR. */
  public static ApplicationMediaCapabilities createFromXml(XmlPullParser xml) {
    Builder b = new Builder();
    try {
      AttributeSet attrs = Xml.asAttributeSet(xml);
      for (int event = xml.getEventType(); event != XmlPullParser.END_DOCUMENT; event = xml.next()) {
        if (event != XmlPullParser.START_TAG || !xml.getName().equals("format")) continue;
        String name = attrs.getAttributeValue("http://schemas.android.com/apk/res/android", "name");
        String supported = attrs.getAttributeValue("http://schemas.android.com/apk/res/android", "supported");
        if (name == null || supported == null) throw new UnsupportedOperationException("Format name and supported must both be specified");
        boolean yes = Boolean.parseBoolean(supported);
        String kind = null;
        switch (name) {
          case "HEVC": (yes ? b.video : b.noVideo).add(MediaFormat.MIMETYPE_VIDEO_HEVC); continue;
          case "VP9": (yes ? b.video : b.noVideo).add(MediaFormat.MIMETYPE_VIDEO_VP9); continue;
          case "AV1": (yes ? b.video : b.noVideo).add(MediaFormat.MIMETYPE_VIDEO_AV1); continue;
          case "HDR10": kind = HDR[0]; break;
          case "HDR10Plus": kind = HDR[1]; break;
          case "Dolby-Vision": kind = HDR[2]; break;
          case "HLG": kind = HDR[3]; break;
          default: Log.w("ApplicationMediaCapabilities", "Invalid format name " + name); continue;
        }
        (yes ? b.hdr : b.noHdr).add(kind);
      }
    } catch (IOException | XmlPullParserException e) { throw new UnsupportedOperationException("Ill-formatted xml file"); }
    return b.build();
  }

  @Override public int describeContents() { return 0; }
  @Override public void writeToParcel(Parcel out, int flags) {
    out.writeStringList(getSupportedVideoMimeTypes());
    out.writeStringList(getUnsupportedVideoMimeTypes());
    out.writeStringList(getSupportedHdrTypes());
    out.writeStringList(getUnsupportedHdrTypes());
  }
  public static final Parcelable.Creator<ApplicationMediaCapabilities> CREATOR = new Parcelable.Creator<ApplicationMediaCapabilities>() {
    private Set<String> next(Parcel in) { return new LinkedHashSet<>(in.createStringArrayList()); }
    @Override public ApplicationMediaCapabilities createFromParcel(Parcel in) { return new ApplicationMediaCapabilities(next(in), next(in), next(in), next(in)); }
    @Override public ApplicationMediaCapabilities[] newArray(int size) { return new ApplicationMediaCapabilities[size]; }
  };
  @Override public String toString() { return "Supported Video MimeTypes: " + video + "Unsupported Video MimeTypes: " + noVideo + "Supported HDR types: " + hdr + "Unsupported HDR types: " + noHdr + "Supported slow motion: false"; }

  public static final class Builder {
    private final Set<String> video = new LinkedHashSet<>(), noVideo = new LinkedHashSet<>(), hdr = new LinkedHashSet<>(), noHdr = new LinkedHashSet<>();
    public Builder() {}
    private static String known(String type) {
      for (String each : HDR) if (each.equalsIgnoreCase(type)) return each;
      throw new IllegalArgumentException("Invalid hdr type: " + type);
    }
    public Builder addSupportedVideoMimeType(String type) { video.add(type); return this; }
    public Builder addUnsupportedVideoMimeType(String type) { noVideo.add(type); return this; }
    public Builder addSupportedHdrType(String type) { hdr.add(known(type)); return this; }
    public Builder addUnsupportedHdrType(String type) { noHdr.add(known(type)); return this; }
    public ApplicationMediaCapabilities build() {
      if (!hdr.isEmpty() && !has(video, MediaFormat.MIMETYPE_VIDEO_HEVC)) throw new UnsupportedOperationException("Only support HEVC mime type");
      return new ApplicationMediaCapabilities(video, noVideo, hdr, noHdr);
    }
  }
}
