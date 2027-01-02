package android.credentials;

/** Why a request to the credential manager gave nothing. */
public class CreateCredentialException extends Exception {
  public static final String TYPE_INTERRUPTED = "android.credentials.CreateCredentialException.TYPE_INTERRUPTED",
      TYPE_NO_CREATE_OPTIONS = "android.credentials.CreateCredentialException.TYPE_NO_CREATE_OPTIONS",
      TYPE_UNKNOWN = "android.credentials.CreateCredentialException.TYPE_UNKNOWN",
      TYPE_USER_CANCELED = "android.credentials.CreateCredentialException.TYPE_USER_CANCELED";
  private final String type;

  public CreateCredentialException(String type, String message, Throwable cause) {
    super(message, cause);
    if (type == null || type.isEmpty()) throw new IllegalArgumentException("type must not be empty");
    this.type = type;
  }
  public CreateCredentialException(String type, String message) { this(type, message, null); }
  public CreateCredentialException(String type, Throwable cause) { this(type, null, cause); }
  public CreateCredentialException(String type) { this(type, null, null); }
  public String getType() { return type; }
}
