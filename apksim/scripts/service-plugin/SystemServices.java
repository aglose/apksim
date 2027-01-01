package check;

import android.content.Context;
import android.credentials.ClearCredentialStateException;
import android.credentials.ClearCredentialStateRequest;
import android.credentials.CredentialManager;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.IInterface;
import android.os.OutcomeReceiver;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import java.lang.reflect.Proxy;

/**
 * Credential Manager, whose service apksim has without a provider, a service that Robolectric has a binder for and one that nobody has. Each second
 * test does without, and finds what there was before. With lasting=true, so that the statics tell the tests apart.
 */
public final class SystemServices implements ApksimPlugin {
  private static final String CREDENTIALS = "android.credentials.ICredentialManager";
  private static int installs;
  private static IBinder robolectrics;

  @Override public void onInstall(PluginContext context) throws Exception {
    boolean with = installs++ % 2 == 0;
    if (installs == 1) robolectrics = service("alarm");
    if (with) {
      Binder credentials = new Binder();
      Class<?> type = Class.forName(CREDENTIALS);
      credentials.attachInterface((IInterface) Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[] {type}, (proxy, method, args) -> {
        if (method.getName().equals("asBinder")) return credentials;
        if (!method.getName().equals("clearCredentialState")) throw new UnsupportedOperationException(method.getName());
        Class.forName("android.credentials.IClearCredentialStateCallback").getMethod("onSuccess").invoke(args[1]);
        return null;
      }), CREDENTIALS);
      Binder alarm = new Binder();
      Binder own = new Binder();
      context.addSystemService("credential", credentials);
      context.addSystemService("alarm", alarm);
      context.addSystemService("check.own", own);
      check(service("alarm") == alarm && service("check.own") == own, "the plugin's binders");
      for (String name : new String[] {"credential", "healthconnect", "webviewupdate"}) {
        try {
          context.addSystemService(name, own);
          throw new AssertionError("a second " + name);
        } catch (IllegalArgumentException expected) {}
      }
    } else {
      check(robolectrics != null && service("alarm") == robolectrics && service("check.own") == null, "what there was before");
    }
    int install = installs;
    context.application().getSystemService(CredentialManager.class).clearCredentialState(new ClearCredentialStateRequest(new Bundle()), null,
        Runnable::run, new OutcomeReceiver<Void, ClearCredentialStateException>() {
          @Override public void onResult(Void nothing) {
            System.err.println("system services " + install + ": cleared");
          }

          @Override public void onError(ClearCredentialStateException e) {
            System.err.println("system services " + install + ": refused");
          }
        });
  }

  private static IBinder service(String name) throws ReflectiveOperationException {
    return (IBinder) Class.forName("android.os.ServiceManager").getMethod("getService", String.class).invoke(null, name);
  }

  private static void check(boolean right, String what) {
    if (!right) throw new AssertionError(what);
  }
}
