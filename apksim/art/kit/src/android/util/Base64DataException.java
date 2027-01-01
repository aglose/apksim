package android.util;

import java.io.IOException;

/** Text that is not Base64. */
public class Base64DataException extends IOException {
  public Base64DataException(String message) { super(message); }
}
