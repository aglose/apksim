package android.net.http;

import java.nio.ByteBuffer;

/** Both directions of an HTTP/2 stream at once. The engine speaks HTTP/1.1 and has none. */
public abstract class BidirectionalStream {
  public static final int STREAM_PRIORITY_HIGHEST = 4, STREAM_PRIORITY_IDLE = 0, STREAM_PRIORITY_LOW = 2,
      STREAM_PRIORITY_LOWEST = 1, STREAM_PRIORITY_MEDIUM = 3;

  public abstract static class Builder {
    public Builder() {}
    public abstract Builder setHttpMethod(String method);
    public abstract Builder addHeader(String name, String value);
    public abstract Builder setPriority(int to);
    public abstract Builder setDelayRequestHeadersUntilFirstFlushEnabled(boolean to);
    public abstract Builder setTrafficStatsTag(int to);
    public abstract Builder setTrafficStatsUid(int to);
    public abstract BidirectionalStream build();
  }

  public interface Callback {
    void onStreamReady(BidirectionalStream stream);
    void onResponseHeadersReceived(BidirectionalStream stream, UrlResponseInfo info);
    void onReadCompleted(BidirectionalStream stream, UrlResponseInfo info, ByteBuffer into, boolean last);
    void onWriteCompleted(BidirectionalStream stream, UrlResponseInfo info, ByteBuffer from, boolean last);
    void onResponseTrailersReceived(BidirectionalStream stream, UrlResponseInfo info, HeaderBlock trailers);
    void onSucceeded(BidirectionalStream stream, UrlResponseInfo info);
    void onFailed(BidirectionalStream stream, UrlResponseInfo info, HttpException error);
    void onCanceled(BidirectionalStream stream, UrlResponseInfo info);
  }

  public BidirectionalStream() {}
  public abstract String getHttpMethod();
  public abstract HeaderBlock getHeaders();
  public abstract int getPriority();
  public abstract boolean isDelayRequestHeadersUntilFirstFlushEnabled();
  public abstract boolean hasTrafficStatsTag();
  public abstract int getTrafficStatsTag();
  public abstract boolean hasTrafficStatsUid();
  public abstract int getTrafficStatsUid();
  public abstract void start();
  public abstract void read(ByteBuffer into);
  public abstract void write(ByteBuffer from, boolean last);
  public abstract void flush();
  public abstract void cancel();
  public abstract boolean isDone();
}
