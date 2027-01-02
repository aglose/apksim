package dev.apksim.processes;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.database.sqlite.SQLiteDatabase;
import android.os.Binder;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Message;
import android.os.Messenger;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Process;
import android.os.RemoteException;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.Arrays;

/** What {@link Deep} and {@link DeepBinder} ask of {@code :remote}, over a Binder of its own. */
public class DeepService extends Service {
  static final int ASK = 1, CALL_BACK = 2, FILE = 3, READ = 4, WRITE = 5, KILL = 6;
  private FileOutputStream open;

  /** The rows of one table, after this process wrote ROW to it (null: none). */
  static String rows(Context c, String row) {
    try (SQLiteDatabase db = c.openOrCreateDatabase("deep.db", MODE_ENABLE_WRITE_AHEAD_LOGGING, null)) {
      db.execSQL("create table if not exists t(x text)");
      if (row != null) db.execSQL("insert into t values(?)", new Object[]{row});
      StringBuilder all = new StringBuilder();
      try (var q = db.rawQuery("select x from t order by rowid", null)) {
        while (q.moveToNext()) all.append(q.getString(0)).append(' ');
      }
      return all.toString().trim();
    }
  }

  private String ask(String what) throws IOException {
    String[] w = what.split(" ");
    switch (w[0]) {
      case "pid": return String.valueOf(Process.myPid());
      case "open": open = new FileOutputStream(getFileStreamPath(w[1]), true); return "open";
      case "append": open.write(w[1].getBytes()); return "written";
      case "close": open.close(); return "closed";
      case "list": {
        String[] names = getFilesDir().list((dir, name) -> name.startsWith(w[1]));
        Arrays.sort(names);
        return Arrays.toString(names);
      }
      case "delete": return String.valueOf(deleteFile(w[1]));
      case "rows": return rows(this, w.length > 1 ? w[1] : null);
      case "throw": throw w[1].equals("security") ? new SecurityException("not you") : new IllegalStateException("not now");
      default: throw new IllegalArgumentException(what);
    }
  }

  private final Binder binder = new Binder() {
    @Override protected boolean onTransact(int code, Parcel in, Parcel out, int flags) throws RemoteException {
      try {
        switch (code) {
          case ASK -> {
            String answer = ask(in.readString());
            out.writeNoException();
            out.writeString(answer);
          }
          case CALL_BACK -> { // DEPTH times there and back, on whichever threads the two processes use for it
            IBinder back = in.readStrongBinder();
            int depth = in.readInt();
            String answer = depth == 0 ? "" : Deep.callBack(back, this, depth - 1);
            out.writeNoException();
            out.writeString("r" + answer);
          }
          case FILE -> {
            ParcelFileDescriptor f = ParcelFileDescriptor.open(getFileStreamPath(in.readString()), ParcelFileDescriptor.MODE_READ_ONLY);
            out.writeNoException();
            out.writeTypedObject(f, 0);
            f.close(); // the Parcel has its own
          }
          case READ -> {
            try (var f = in.readTypedObject(ParcelFileDescriptor.CREATOR); var s = new FileInputStream(f.getFileDescriptor())) {
              String text = new String(s.readAllBytes());
              out.writeNoException();
              out.writeString(text.length() > 100 ? text.length() + " " + text.hashCode() : text);
            }
          }
          case WRITE -> {
            ParcelFileDescriptor f = in.readTypedObject(ParcelFileDescriptor.CREATOR);
            String text = in.readString();
            new Thread(() -> {
              try (var s = new ParcelFileDescriptor.AutoCloseOutputStream(f)) { s.write(text.getBytes()); }
              catch (IOException e) { throw new IllegalStateException(e); }
            }, "writes").start();
            out.writeNoException();
          }
          case KILL -> Process.killProcess(Process.myPid());
          default -> { return super.onTransact(code, in, out, flags); }
        }
        return true;
      } catch (IOException e) {
        throw new IllegalStateException(e.toString());
      }
    }
  };

  private final Messenger messenger = new Messenger(new Handler(Looper.getMainLooper()) {
    @Override public void handleMessage(Message m) {
      Message back = Message.obtain(null, m.what + 1, m.arg1 * 2, Process.myPid());
      try { m.replyTo.send(back); }
      catch (RemoteException ignored) {}
    }
  });

  @Override public IBinder onBind(Intent i) { return "messenger".equals(i.getAction()) ? messenger.getBinder() : binder; }
}
