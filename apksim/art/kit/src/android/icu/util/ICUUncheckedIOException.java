package android.icu.util;

public class ICUUncheckedIOException extends RuntimeException {
  public ICUUncheckedIOException() {}
  public ICUUncheckedIOException(String message) { super(message); }
  public ICUUncheckedIOException(Throwable cause) { super(cause); }
  public ICUUncheckedIOException(String message, Throwable cause) { super(message, cause); }
}
