package android.media;

import java.util.List;
import java.util.UUID;

/** This device has no DRM scheme, so no object of this class can be made. */
public final class MediaDrm implements AutoCloseable {
  public static final int EVENT_KEY_EXPIRED = 3, EVENT_KEY_REQUIRED = 2, EVENT_PROVISION_REQUIRED = 1,
      EVENT_SESSION_RECLAIMED = 5, EVENT_VENDOR_DEFINED = 4, HDCP_LEVEL_UNKNOWN = 0, HDCP_NONE = 1,
      HDCP_NO_DIGITAL_OUTPUT = 2147483647, HDCP_V1 = 2, HDCP_V2 = 3, HDCP_V2_1 = 4, HDCP_V2_2 = 5, HDCP_V2_3 = 6,
      KEY_TYPE_OFFLINE = 2, KEY_TYPE_RELEASE = 3, KEY_TYPE_STREAMING = 1, OFFLINE_LICENSE_STATE_RELEASED = 2,
      OFFLINE_LICENSE_STATE_UNKNOWN = 0, OFFLINE_LICENSE_STATE_USABLE = 1, SECURITY_LEVEL_HW_SECURE_ALL = 5,
      SECURITY_LEVEL_HW_SECURE_CRYPTO = 3, SECURITY_LEVEL_HW_SECURE_DECODE = 4, SECURITY_LEVEL_SW_SECURE_CRYPTO = 1,
      SECURITY_LEVEL_SW_SECURE_DECODE = 2, SECURITY_LEVEL_UNKNOWN = 0;
  public static final String PROPERTY_ALGORITHMS = "algorithms", PROPERTY_DESCRIPTION = "description",
      PROPERTY_DEVICE_UNIQUE_ID = "deviceUniqueId", PROPERTY_VENDOR = "vendor", PROPERTY_VERSION = "version";
  public MediaDrm(UUID uuid) throws UnsupportedSchemeException {
    if (uuid == null) throw new IllegalArgumentException("uuid is null");
    throw new UnsupportedSchemeException("Failed to instantiate drm object.");
  }
  public static boolean isCryptoSchemeSupported(UUID uuid) { return false; }
  public static boolean isCryptoSchemeSupported(UUID uuid, String mimeType) { return false; }
  public static boolean isCryptoSchemeSupported(UUID uuid, String mimeType, int securityLevel) { return false; }
  public static List<UUID> getSupportedCryptoSchemes() { return List.of(); }
  public static int getMaxSecurityLevel() { return 6; } // SECURITY_LEVEL_MAX
  @Override public void close() {}

  /** What an app reads from a failed session. */
  public static class MediaDrmStateException extends IllegalStateException implements MediaDrmThrowable {
    private final int code;
    MediaDrmStateException(int code, String message) { super(message); this.code = code; }
    public int getErrorCode() { return code; }
    public boolean isTransient() { return code == 25 || code == 19; } // resource contention, a lost connection to the service
    public String getDiagnosticInfo() { return "android.media.MediaDrm.error_" + (code < 0 ? "neg_" : "") + Math.abs(code); }
  }
  public static final class SessionException extends RuntimeException implements MediaDrmThrowable {
    public static final int ERROR_RESOURCE_CONTENTION = 1, ERROR_UNKNOWN = 0;
    private final int code;
    public SessionException(int errorCode, String detailMessage) { super(detailMessage); code = errorCode; }
    public int getErrorCode() { return code; }
    public boolean isTransient() { return code == ERROR_RESOURCE_CONTENTION; }
  }
  public interface OnEventListener { void onEvent(MediaDrm md, byte[] sessionId, int event, int extra, byte[] data); }
  public interface OnExpirationUpdateListener { void onExpirationUpdate(MediaDrm md, byte[] sessionId, long expirationTime); }
  public interface OnSessionLostStateListener { void onSessionLostState(MediaDrm md, byte[] sessionId); }
  public interface OnKeyStatusChangeListener { void onKeyStatusChange(MediaDrm md, byte[] sessionId, List<KeyStatus> keyInformation, boolean hasNewUsableKey); }
  public static final class KeyStatus {
    public static final int STATUS_EXPIRED = 1, STATUS_INTERNAL_ERROR = 4, STATUS_OUTPUT_NOT_ALLOWED = 2,
        STATUS_PENDING = 3, STATUS_USABLE = 0, STATUS_USABLE_IN_FUTURE = 5;
    private final byte[] id;
    private final int code;
    KeyStatus(byte[] id, int code) { this.id = id; this.code = code; }
    public int getStatusCode() { return code; }
    public byte[] getKeyId() { return id; }
  }
}
