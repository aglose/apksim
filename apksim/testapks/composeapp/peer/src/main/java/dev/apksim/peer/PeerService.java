package dev.apksim.peer;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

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

    @Override
    public ParcelFileDescriptor openNote() throws RemoteException {
      try {
        File f = new File(getFilesDir(), "note.txt");
        try (FileOutputStream o = new FileOutputStream(f)) {
          o.write(("note from " + getPackageName()).getBytes(StandardCharsets.UTF_8));
        }
        return ParcelFileDescriptor.open(f, ParcelFileDescriptor.MODE_READ_ONLY);
      } catch (IOException e) {
        throw new RemoteException(e.toString());
      }
    }

    @Override
    public String readFile(ParcelFileDescriptor file) {
      try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(file)) {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        for (int n; (n = in.read(buf)) > 0; ) b.write(buf, 0, n);
        return b.toString("UTF-8");
      } catch (IOException e) {
        return "failed: " + e;
      }
    }
  };

  @Override
  public IBinder onBind(Intent intent) {
    return binder;
  }
}
