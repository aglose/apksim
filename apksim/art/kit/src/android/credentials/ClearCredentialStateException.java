package android.credentials;

/** Why a request to the credential manager gave nothing. */
public class ClearCredentialStateException extends Exception {
  public static final String TYPE_UNKNOWN = "android.credentials.ClearCredentialStateException.TYPE_UNKNOWN";
  private final String type;

  public ClearCredentialStateException(String type, String message, Throwable cause) {
    super(message, cause);
    if (type == null || type.isEmpty()) throw new IllegalArgumentException("type must not be empty");
    this.type = type;
  }
  public ClearCredentialStateException(String type, String message) { this(type, message, null); }
  public ClearCredentialStateException(String type, Throwable cause) { this(type, null, cause); }
  public ClearCredentialStateException(String type) { this(type, null, null); }
  public String getType() { return type; }
}
