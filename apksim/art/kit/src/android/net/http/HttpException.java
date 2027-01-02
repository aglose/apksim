package android.net.http;

import java.io.IOException;

/** A request failed. */
public class HttpException extends IOException {
  public HttpException(String message, Throwable cause) { super(message, cause); }
}
