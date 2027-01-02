package android.net.http;

/** A request over QUIC failed. This engine speaks no QUIC, so none is thrown. */
public abstract class QuicException extends NetworkException {
  protected QuicException(String message, Throwable cause) { super(message, cause); }
}
