package android.media;

import java.util.Objects;

/** Anchors a media presentation time to monotonic system time and playback clock rate. */
public final class MediaTimestamp {
  public static final MediaTimestamp TIMESTAMP_UNKNOWN = new MediaTimestamp(-1L, -1L, 0.0f);

  private final long mediaTimeUs;
  private final long nanoTime;
  private final float clockRate;

  public MediaTimestamp(long mediaTimeUs, long nanoTimeNs, float clockRate) {
    this.mediaTimeUs = mediaTimeUs;
    this.nanoTime = nanoTimeNs;
    this.clockRate = clockRate;
  }

  public MediaTimestamp() {
    this(0L, 0L, 1.0f);
  }

  public long getAnchorMediaTimeUs() { return mediaTimeUs; }
  public long getAnchorSytemNanoTime() { return nanoTime; }
  public long getAnchorSystemNanoTime() { return nanoTime; }
  public float getMediaClockRate() { return clockRate; }

  @Override
  public boolean equals(Object obj) {
    if (this == obj) return true;
    if (!(obj instanceof MediaTimestamp that)) return false;
    return mediaTimeUs == that.mediaTimeUs && nanoTime == that.nanoTime
        && Float.compare(clockRate, that.clockRate) == 0;
  }

  @Override
  public int hashCode() {
    return Objects.hash(mediaTimeUs, nanoTime, clockRate);
  }

  @Override
  public String toString() {
    return "MediaTimestamp{mediaTimeUs=" + mediaTimeUs + ", nanoTime=" + nanoTime + ", clockRate=" + clockRate + "}";
  }
}
