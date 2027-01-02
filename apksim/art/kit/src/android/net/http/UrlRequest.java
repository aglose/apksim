package android.net.http;

import android.net.Network;
import java.nio.ByteBuffer;
import java.util.concurrent.Executor;

/** One request, driven by its callback. */
public abstract class UrlRequest {
  public static final int REQUEST_PRIORITY_HIGHEST = 4, REQUEST_PRIORITY_IDLE = 0, REQUEST_PRIORITY_LOW = 2,
      REQUEST_PRIORITY_LOWEST = 1, REQUEST_PRIORITY_MEDIUM = 3;

  public abstract static class Builder {
    Builder() {}
    public abstract Builder setHttpMethod(String method);
    public abstract Builder addHeader(String name, String value);
    public abstract Builder setCacheDisabled(boolean to);
    public abstract Builder setPriority(int to);
    public abstract Builder setUploadDataProvider(UploadDataProvider from, Executor executor);
    public abstract Builder setDirectExecutorAllowed(boolean to);
    public abstract Builder bindToNetwork(Network to);
    public abstract Builder setTrafficStatsTag(int to);
    public abstract Builder setTrafficStatsUid(int to);
    public abstract UrlRequest build();
  }

  public interface Callback {
    void onRedirectReceived(UrlRequest request, UrlResponseInfo info, String to) throws Exception;
    void onResponseStarted(UrlRequest request, UrlResponseInfo info) throws Exception;
    void onReadCompleted(UrlRequest request, UrlResponseInfo info, ByteBuffer into) throws Exception;
    void onSucceeded(UrlRequest request, UrlResponseInfo info);
    void onFailed(UrlRequest request, UrlResponseInfo info, HttpException error);
    void onCanceled(UrlRequest request, UrlResponseInfo info);
  }

  public static class Status {
    Status() {}
    public static final int CONNECTING = 10, DOWNLOADING_PAC_FILE = 5, ESTABLISHING_PROXY_TUNNEL = 8, IDLE = 0,
        INVALID = -1, READING_RESPONSE = 14, RESOLVING_HOST = 9, RESOLVING_HOST_IN_PAC_FILE = 7,
        RESOLVING_PROXY_FOR_URL = 6, SENDING_REQUEST = 12, SSL_HANDSHAKE = 11, WAITING_FOR_AVAILABLE_SOCKET = 2,
        WAITING_FOR_CACHE = 4, WAITING_FOR_DELEGATE = 3, WAITING_FOR_RESPONSE = 13,
        WAITING_FOR_STALLED_SOCKET_POOL = 1;
  }

  public interface StatusListener { void onStatus(int status); }

  UrlRequest() {}
  public abstract String getHttpMethod();
  public abstract HeaderBlock getHeaders();
  public abstract boolean isCacheDisabled();
  public abstract boolean isDirectExecutorAllowed();
  public abstract int getPriority();
  public abstract boolean hasTrafficStatsTag();
  public abstract int getTrafficStatsTag();
  public abstract boolean hasTrafficStatsUid();
  public abstract int getTrafficStatsUid();
  public abstract void start();
  public abstract void followRedirect();
  public abstract void read(ByteBuffer into);
  public abstract void cancel();
  public abstract boolean isDone();
  public abstract void getStatus(StatusListener listener);
}
