package android.credentials;

import android.content.Context;
import android.content.pm.PackageManager;

/** What a request would find: here nothing, as no provider is installed. */
public final class PrepareGetCredentialResponse {
  public static final class PendingGetCredentialHandle {
    final GetCredentialRequest request;
    PendingGetCredentialHandle(GetCredentialRequest request) { this.request = request; }
  }

  private final Context app;
  private final PendingGetCredentialHandle handle;
  PrepareGetCredentialResponse(Context app, GetCredentialRequest request) {
    this.app = app;
    handle = new PendingGetCredentialHandle(request);
  }
  /** Whether there is anything is told only to an app with the permission to ask. */
  private boolean told() {
    String permission = "android.permission.CREDENTIAL_MANAGER_QUERY_CANDIDATE_CREDENTIALS";
    if (app.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) throw new SecurityException("Caller does not have permission: " + permission);
    return false;
  }
  public boolean hasCredentialResults(String type) { return told(); }
  public boolean hasAuthenticationResults() { return told(); }
  public boolean hasRemoteResults() { return told(); }
  public PendingGetCredentialHandle getPendingGetCredentialHandle() { return handle; }
}
