package android.net.http;

/** Told when a piece of a request's body is there. */
public abstract class UploadDataSink {
  public UploadDataSink() {}
  public abstract void onReadSucceeded(boolean last);
  public abstract void onReadError(Exception e);
  public abstract void onRewindSucceeded();
  public abstract void onRewindError(Exception e);
}
