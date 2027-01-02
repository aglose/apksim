package android.media;

/** What failed below a DRM call, for reports. */
public interface MediaDrmThrowable {
  default int getErrorContext() { return 0; }
  default int getOemError() { return 0; }
  default int getVendorError() { return 0; }
}
