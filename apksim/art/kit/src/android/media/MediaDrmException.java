package android.media;

public class MediaDrmException extends Exception implements MediaDrmThrowable {
  public MediaDrmException(String detailMessage) { super(detailMessage); }
}
