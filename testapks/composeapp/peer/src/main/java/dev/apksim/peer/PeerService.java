package dev.apksim.peer;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;
import android.os.RemoteException;

/**
 * An exported service another app binds (dev.apksim.peer.BIND), answering through AIDL (IPeerService): the test app's
 * apksim://crossapp screen calls it across apps (scripts/crossapp-check.py).
 */
public class PeerService extends Service {
  private final IPeerService.Stub binder = new IPeerService.Stub() {
    @Override
    public int add(int a, int b) {
      return a + b;
    }

    @Override
    public String greet(String name) {
      return "hello " + name + " from " + getPackageName();
    }

    @Override
    public void ping(int n, IPeerCallback callback) throws RemoteException {
      callback.pong(n + 1, getPackageName());
    }

    @Override
    public IBinder echo(IBinder b) {
      return b;
    }
  };

  @Override
  public IBinder onBind(Intent intent) {
    return binder;
  }
}
