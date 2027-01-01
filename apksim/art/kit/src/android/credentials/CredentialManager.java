package android.credentials;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.CancellationSignal;
import android.os.OutcomeReceiver;
import java.util.Objects;
import java.util.concurrent.Executor;

/** The credential manager of a device on which no password or passkey provider is set up: every request says that nothing is there. */
public final class CredentialManager {
  private final Context app;
  CredentialManager(Context app) { this.app = app; }

  /** The system answers from a thread of its own, never within the request. */
  private static void answer(Executor executor, Runnable what) {
    Thread system = new Thread(() -> executor.execute(what), "binder:credentials");
    system.setDaemon(true);
    system.start();
  }

  private void require(String permission) {
    if (app.checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) throw new SecurityException("Caller does not have permission: " + permission);
  }

  /** Browsers may speak for a site and choose the providers. Both need a permission. */
  private void allowed(GetCredentialRequest request) {
    if (request.getOrigin() != null) require("android.permission.CREDENTIAL_MANAGER_SET_ORIGIN");
    for (CredentialOption option : request.getCredentialOptions())
      if (!option.getAllowedProviders().isEmpty()) require("android.permission.CREDENTIAL_MANAGER_SET_ALLOWED_PROVIDERS");
  }

  public void getCredential(Context context, GetCredentialRequest request, CancellationSignal cancel, Executor executor, OutcomeReceiver<GetCredentialResponse, GetCredentialException> done) {
    Objects.requireNonNull(request, "request must not be null");
    none(context, request, "No credentials available on this device.", cancel, executor, done);
  }
  public void getCredential(Context context, PrepareGetCredentialResponse.PendingGetCredentialHandle handle, CancellationSignal cancel, Executor executor, OutcomeReceiver<GetCredentialResponse, GetCredentialException> done) {
    Objects.requireNonNull(handle, "pendingGetCredentialHandle must not be null");
    // A phone gives no message here.
    none(context, handle.request, null, cancel, executor, done);
  }
  private void none(Context context, GetCredentialRequest request, String message, CancellationSignal cancel, Executor executor, OutcomeReceiver<GetCredentialResponse, GetCredentialException> done) {
    Objects.requireNonNull(context, "context must not be null");
    Objects.requireNonNull(executor, "executor must not be null");
    Objects.requireNonNull(done, "callback must not be null");
    if (cancel != null && cancel.isCanceled()) return;
    allowed(request);
    answer(executor, () -> done.onError(new GetCredentialException(GetCredentialException.TYPE_NO_CREDENTIAL, message)));
  }

  public void prepareGetCredential(GetCredentialRequest request, CancellationSignal cancel, Executor executor, OutcomeReceiver<PrepareGetCredentialResponse, GetCredentialException> done) {
    Objects.requireNonNull(request, "request must not be null");
    Objects.requireNonNull(executor, "executor must not be null");
    Objects.requireNonNull(done, "callback must not be null");
    if (cancel != null && cancel.isCanceled()) return;
    allowed(request);
    answer(executor, () -> done.onResult(new PrepareGetCredentialResponse(app, request)));
  }

  public void createCredential(Context context, CreateCredentialRequest request, CancellationSignal cancel, Executor executor, OutcomeReceiver<CreateCredentialResponse, CreateCredentialException> done) {
    Objects.requireNonNull(request, "request must not be null");
    Objects.requireNonNull(context, "context must not be null");
    Objects.requireNonNull(executor, "executor must not be null");
    Objects.requireNonNull(done, "callback must not be null");
    if (cancel != null && cancel.isCanceled()) return;
    if (request.getOrigin() != null) require("android.permission.CREDENTIAL_MANAGER_SET_ORIGIN");
    answer(executor, () -> done.onError(new CreateCredentialException(CreateCredentialException.TYPE_NO_CREATE_OPTIONS, "No create options available.")));
  }

  /** With no provider to tell, a phone reports an error of this type and not one of the constants. */
  public void clearCredentialState(ClearCredentialStateRequest request, CancellationSignal cancel, Executor executor, OutcomeReceiver<Void, ClearCredentialStateException> done) {
    Objects.requireNonNull(request, "request must not be null");
    Objects.requireNonNull(executor, "executor must not be null");
    Objects.requireNonNull(done, "callback must not be null");
    if (cancel != null && cancel.isCanceled()) return;
    answer(executor, () -> done.onError(new ClearCredentialStateException("UNKNOWN", "No credentials available on this device")));
  }

  public boolean isEnabledCredentialProviderService(ComponentName provider) {
    Objects.requireNonNull(provider, "componentName must not be null");
    if (!provider.getPackageName().equals(app.getPackageName())) throw new IllegalArgumentException("provider not from calling package");
    return false;
  }
}
