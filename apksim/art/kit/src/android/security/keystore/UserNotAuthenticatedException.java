package android.security.keystore;

public class UserNotAuthenticatedException extends java.security.InvalidKeyException {
  public UserNotAuthenticatedException() { super("User not authenticated"); }
  public UserNotAuthenticatedException(String message) { super(message); }
  public UserNotAuthenticatedException(String message, Throwable cause) { super(message, cause); }
}
