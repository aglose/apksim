package android.credentials;

/** Why a request to the credential manager gave nothing. */
public class GetCredentialException extends Exception {
  public static final String TYPE_INTERRUPTED = "android.credentials.GetCredentialException.TYPE_INTERRUPTED",
      TYPE_NO_CREDENTIAL = "android.credentials.GetCredentialException.TYPE_NO_CREDENTIAL",
      TYPE_UNKNOWN = "android.credentials.GetCredentialException.TYPE_UNKNOWN",
      TYPE_USER_CANCELED = "android.credentials.GetCredentialException.TYPE_USER_CANCELED";
  private final String type;

  public GetCredentialException(String type, String message, Throwable cause) {
    super(message, cause);
    if (type == null || type.isEmpty()) throw new IllegalArgumentException("type must not be empty");
    this.type = type;
  }
  public GetCredentialException(String type, String message) { this(type, message, null); }
  public GetCredentialException(String type, Throwable cause) { this(type, null, cause); }
  public GetCredentialException(String type) { this(type, null, null); }
  public String getType() { return type; }
}
