package android.net.http;

/** The app's own callback threw. */
public abstract class CallbackException extends HttpException {
  protected CallbackException(String message, Throwable cause) { super(message, cause); }
}
