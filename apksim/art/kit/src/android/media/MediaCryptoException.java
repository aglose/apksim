package android.media;

public final class MediaCryptoException extends Exception implements MediaDrmThrowable {
  public MediaCryptoException(String detailMessage) { super(detailMessage); }
}
