package dev.apksim.processes;

import android.content.ContentValues;
import android.content.Intent;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import java.io.FileInputStream;

/** What the kernel's binder driver and descriptors do that the default engine does not: only the ART engine passes these. */
public class DeepBinder extends Deep {
  private final Object lock = new Object();

  @Override void checks() throws Exception {
    IBinder remote = remote();
    var resolver = getContentResolver();
    Uri uri = Uri.parse("content://" + getPackageName() + ".remote/items");
    Bundle extras = new Bundle();
    extras.putString("suffix", "item");
    extras.putInt("update", 17);
    extras.putInt("delete", 9);
    same("insert passes provider extras", uri + "/item", () -> resolver.insert(uri, new ContentValues(), extras).toString());
    same("update passes provider extras", 17, () -> resolver.update(uri, new ContentValues(), extras));
    same("delete passes provider extras", 9, () -> resolver.delete(uri, extras));

    Binder here = new Binder() {
      @Override protected boolean onTransact(int code, Parcel in, Parcel out, int flags) throws RemoteException {
        if (code != DeepService.CALL_BACK) return super.onTransact(code, in, out, flags);
        IBinder back = in.readStrongBinder();
        int depth = in.readInt();
        String answer;
        synchronized (lock) { answer = depth == 0 ? "" : callBack(back, this, depth - 1); }
        out.writeNoException();
        out.writeString("h" + answer);
        return true;
      }
    };
    same("a call back needs a monitor its caller holds", "rhrhrhr", () -> {
      synchronized (lock) { return callBack(remote, here, 6); }
    });
    same("and the same from the main thread", "rhrhr", () -> {
      var answer = new java.util.concurrent.FutureTask<>(() -> { synchronized (lock) { return callBack(remote, here, 4); } });
      runOnUiThread(answer);
      return answer.get();
    });
    same("a remote stop ignores a pipe in the intent extras", -1, () -> {
      Intent service = new Intent(this, RemoteService.class);
      startService(service);
      ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
      try (var reader = new ParcelFileDescriptor.AutoCloseInputStream(pipe[0])) {
        try (var writer = pipe[1]) {
          if (!stopService(service.putExtra("unused", writer))) throw new AssertionError("service not stopped");
        }
        return reader.read(); // EOF with the only writer closed
      }
    });
    String text = "0123456789".repeat(30_000); // more than a pipe holds
    same("a pipe read there", text.length() + " " + text.hashCode(), () -> {
      ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
      new Thread(() -> {
        try (var s = new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])) { s.write(text.getBytes()); }
        catch (java.io.IOException e) { throw new IllegalStateException(e); }
      }, "writes").start();
      return toFile(remote, pipe[0]);
    });
    same("a pipe written there", "written there", () -> {
      ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createPipe();
      Parcel in = Parcel.obtain(), out = Parcel.obtain();
      in.writeTypedObject(pipe[1], 0);
      in.writeString("written there");
      pipe[1].close();
      remote.transact(DeepService.WRITE, in, out, 0);
      out.readException();
      in.recycle(); // it has the pipe's write end too
      try (var s = new FileInputStream(pipe[0].getFileDescriptor())) { return new String(s.readAllBytes()); }
    });
  }
}
