package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.content.ComponentName;
import android.content.Intent;
import android.graphics.Point;
import android.graphics.Rect;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Message;
import android.os.Messenger;
import android.os.Parcel;
import android.os.ParcelUuid;
import android.os.Parcelable;
import android.os.RemoteCallbackList;
import android.os.ResultReceiver;
import android.text.TextUtils;
import android.util.Size;
import android.util.SparseArray;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

final class Parcels {
  private Parcels() {}

  interface Fill { void into(Parcel p) throws Exception; }
  interface Take { Object from(Parcel p) throws Exception; }

  static Object trip(Fill fill, Take take) throws Exception {
    Parcel p = Parcel.obtain();
    try {
      fill.into(p);
      p.setDataPosition(0);
      return take.from(p);
    } finally {
      p.recycle();
    }
  }

  /** The same values through marshall and unmarshall, as an app stores a Parcel in a file. */
  static Object bytes(Fill fill, Take take) throws Exception {
    Parcel p = Parcel.obtain();
    fill.into(p);
    byte[] all = p.marshall();
    p.recycle();
    return trip(q -> { q.unmarshall(all, 0, all.length); }, take);
  }

  static void values() {
    ClassLoader loader = Parcels.class.getClassLoader();
    fact("parcel.numbers", () -> trip(p -> {
      p.writeInt(7); p.writeLong(1L << 40); p.writeFloat(1.5f); p.writeDouble(-2.25); p.writeByte((byte) -3); p.writeString("a\u00e9");
      p.writeString(null); p.writeBoolean(true);
    }, p -> Arrays.asList(p.readInt(), p.readLong(), p.readFloat(), p.readDouble(), p.readByte(), p.readString(), p.readString(), p.readBoolean())));
    fact("parcel.sizes", () -> {
      Parcel p = Parcel.obtain();
      StringBuilder sizes = new StringBuilder();
      p.writeInt(1); sizes.append(p.dataSize()).append(' ');
      p.writeString("abc"); sizes.append(p.dataSize()).append(' ');
      p.writeString(null); sizes.append(p.dataSize()).append(' ');
      p.writeByteArray(new byte[5]); sizes.append(p.dataSize()).append(' ');
      p.writeBooleanArray(new boolean[2]); sizes.append(p.dataSize()).append(' ');
      p.writeTypedObject(new Note("x", 1), 0); sizes.append(p.dataSize()).append(' ').append(p.dataAvail()).append(' ').append(p.dataPosition());
      return sizes;
    });
    fact("parcel.marshalled", () -> {
      Parcel p = Parcel.obtain();
      p.writeInt(258); p.writeString("ab"); p.writeLong(-1);
      return p.marshall();
    });
    fact("parcel.stored", () -> {
      android.os.Bundle in = new android.os.Bundle();
      in.putSerializable("flag", new java.util.concurrent.atomic.AtomicBoolean(true));
      in.putSerializable("list", new ArrayList<>(Arrays.asList("a", 2)));
      in.putSize("size", new android.util.Size(3, 4));
      android.text.SpannableString text = new android.text.SpannableString("bold");
      text.setSpan(new android.text.style.StyleSpan(1), 1, 3, 33);
      in.putCharSequence("text", text);
      return bytes(p -> p.writeBundle(in), p -> {
        android.os.Bundle out = p.readBundle(Parcels.class.getClassLoader());
        android.text.Spanned t = (android.text.Spanned) out.getCharSequence("text");
        android.text.style.StyleSpan[] spans = t.getSpans(0, 4, android.text.style.StyleSpan.class);
        return Arrays.asList(out.getSerializable("flag"), out.getSerializable("list"), out.getSize("size"), t.toString(), spans.length, spans[0].getStyle(), t.getSpanStart(spans[0]), t.getSpanEnd(spans[0]), t.getSpanFlags(spans[0]));
      });
    });
    fact("parcel.pastEnd", () -> trip(p -> p.writeInt(1), p -> Arrays.asList(p.readInt(), p.readInt(), p.readString(), p.createIntArray().length, p.dataAvail())));
    fact("parcel.arrays", () -> trip(p -> {
      p.writeIntArray(new int[]{1, 2}); p.writeLongArray(new long[]{3}); p.writeFloatArray(new float[]{.5f}); p.writeDoubleArray(null);
      p.writeStringArray(new String[]{"a", null}); p.writeCharArray(new char[]{'z'}); p.writeByteArray(new byte[]{9, 8, 7}, 1, 2);
    }, p -> new Object[]{p.createIntArray(), p.createLongArray(), p.createFloatArray(), p.createDoubleArray(), p.createStringArray(),
        p.createCharArray(), p.createByteArray()}));
    fact("parcel.badLength", () -> trip(p -> p.writeIntArray(new int[]{1, 2}), p -> { p.readIntArray(new int[3]); return "read"; }));
    fact("parcel.value", () -> bytes(p -> {
      for (Object v : new Object[]{null, 1, 2L, "s", true, 1.5f, 2.5, (byte) 1, (short) 2, 'c', new int[]{1}, new String[]{"x"}, Arrays.asList(1, "two", null)}) p.writeValue(v);
    }, p -> { Object[] all = new Object[13]; for (int i = 0; i < 13; i++) all[i] = p.readValue(loader); return all; }));
    fact("parcel.map", () -> trip(p -> p.writeMap(Collections.singletonMap("k", 5L)), p -> { Map<String, Object> m = new HashMap<>(); p.readMap(m, loader); return m; }));
    fact("parcel.hashMap", () -> bytes(p -> p.writeValue(new HashMap<>(Collections.singletonMap("k", "v"))), p -> p.readValue(loader)));
    fact("parcel.list", () -> trip(p -> p.writeList(Arrays.asList(new Note("n", 2), "t")), p -> p.readArrayList(loader)));
    fact("parcel.stringList", () -> trip(p -> p.writeStringList(Arrays.asList("b", "a")), p -> p.createStringArrayList()));
    fact("parcel.parcelable", () -> trip(p -> { p.writeParcelable(new Note("n", 3), 0); p.writeParcelable(null, 0); },
        p -> Arrays.asList(p.readParcelable(loader), (Object) p.readParcelable(loader))));
    fact("parcel.parcelableClass", () -> trip(p -> p.writeParcelable(new Note("n", 3), 0), p -> p.readParcelable(null, Note.class)));
    fact("parcel.typed", () -> trip(p -> { p.writeTypedList(Arrays.asList(new Note("a", 1), null)); p.writeTypedArray(new Note[]{new Note("b", 2)}, 0); p.writeTypedObject(null, 0); },
        p -> Arrays.asList(p.createTypedArrayList(Note.CREATOR), Arrays.asList(p.createTypedArray(Note.CREATOR)), p.readTypedObject(Note.CREATOR))));
    fact("parcel.parcelableArray", () -> trip(p -> p.writeParcelableArray(new Parcelable[]{new Note("a", 1)}, 0), p -> {
      Parcelable[] all = p.readParcelableArray(loader);
      return all.getClass().getSimpleName() + Arrays.toString(all);
    }));
    fact("parcel.sparse", () -> trip(p -> { SparseArray<Object> s = new SparseArray<>(); s.put(4, "four"); p.writeSparseArray(s); },
        p -> { SparseArray<Object> s = p.readSparseArray(loader); return s.size() + ":" + s.keyAt(0) + "=" + s.valueAt(0); }));
    fact("parcel.bundle", () -> bytes(p -> { Bundle b = new Bundle(); b.putInt("i", 1); b.putString("s", "t"); b.putParcelable("n", new Note("in", 4)); p.writeBundle(b); },
        p -> { Bundle b = p.readBundle(loader); return b.size() + " " + b.getInt("i") + b.getString("s") + b.getParcelable("n"); }));
    fact("parcel.serializable", () -> trip(p -> { p.writeSerializable(TimeUnit.DAYS); p.writeSerializable(new ArrayList<>(Arrays.asList(1, 2))); },
        p -> Arrays.asList(p.readSerializable(), p.readSerializable())));
    fact("parcel.platform", () -> trip(p -> {
      p.writeParcelable(Uri.parse("content://a/b"), 0); p.writeParcelable(new ComponentName("p", ".C"), 0); p.writeParcelable(new Rect(1, 2, 3, 4), 0);
      p.writeParcelable(new Point(5, 6), 0); p.writeParcelable(new Intent("act").putExtra("e", 1), 0);
    }, p -> {
      Object uri = p.readParcelable(loader), name = p.readParcelable(loader), rect = p.readParcelable(loader), point = p.readParcelable(loader);
      Intent intent = p.readParcelable(loader);
      return Arrays.asList(uri, name, rect, point, intent.getAction(), intent.getIntExtra("e", 0));
    }));
    fact("parcel.creators", () -> trip(p -> { new Rect(1, 2, 3, 4).writeToParcel(p, 0); Uri.writeToParcel(p, Uri.parse("x:y")); Uri.writeToParcel(p, null); },
        p -> Arrays.asList(Rect.CREATOR.createFromParcel(p), Uri.CREATOR.createFromParcel(p), Uri.CREATOR.createFromParcel(p), Rect.CREATOR.newArray(2).length)));
    fact("parcel.size", () -> trip(p -> { p.writeSize(new Size(3, 4)); }, p -> p.readSize()));
    fact("parcel.text", () -> trip(p -> TextUtils.writeToParcel("plain", p, 0), p -> TextUtils.CHAR_SEQUENCE_CREATOR.createFromParcel(p)));
    fact("parcel.noClass", () -> trip(p -> { p.writeString("no.such.Thing"); }, p -> p.readParcelable(loader)).toString());
    fact("parcel.exception", () -> trip(p -> p.writeException(new IllegalStateException("why")), p -> { p.readException(); return "none"; }));
    fact("parcel.noException", () -> trip(p -> { p.writeNoException(); p.writeInt(3); }, p -> { p.readException(); return p.readInt(); }));
    fact("parcel.token", () -> trip(p -> p.writeInterfaceToken("one"), p -> { p.enforceInterface("two"); return "same"; }));
    fact("parcel.append", () -> {
      Parcel a = Parcel.obtain(), b = Parcel.obtain();
      a.writeInt(1); a.writeParcelable(new Note("ap", 1), 0);
      b.writeInt(9); b.appendFrom(a, 4, a.dataSize() - 4); b.setDataPosition(4);
      return b.readParcelable(loader);
    });
    fact("parcel.marshallBinder", () -> bytes(p -> p.writeStrongBinder(new Binder()), p -> "read"));
    fact("parcel.uuid", () -> trip(p -> new ParcelUuid(new UUID(1, 2)).writeToParcel(p, 0), p -> ParcelUuid.CREATOR.createFromParcel(p)));
    fact("uuid.text", () -> ParcelUuid.fromString("0000180d-0000-1000-8000-00805f9b34fb") + " " + new ParcelUuid(new UUID(1, 2)).equals(new ParcelUuid(new UUID(1, 2))));
  }

  static void binders() {
    Calls.Stub calls = new Calls.Stub() { @Override public int add(int a, int b) {
      if (a < 0) throw new IllegalArgumentException("negative");
      return a + b;
    } };
    fact("binder.local", () -> Calls.Stub.asInterface(calls) == calls);
    fact("binder.proxy", () -> new Calls.Proxy(calls).add(2, 3));
    fact("binder.throws", () -> new Calls.Proxy(calls).add(-2, 3));
    fact("binder.descriptor", () -> calls.getInterfaceDescriptor() + " " + new Binder("d").getInterfaceDescriptor() + " " + new Binder().getInterfaceDescriptor());
    fact("binder.other", () -> new Binder().queryLocalInterface("x") + " " + calls.queryLocalInterface("x"));
    fact("binder.unknown", () -> { Parcel p = Parcel.obtain(); return new Binder().transact(77, p, p, 0); });
    fact("binder.alive", () -> calls.isBinderAlive() + " " + calls.pingBinder() + " " + calls.unlinkToDeath(() -> {}, 0));
    fact("binder.parcel", () -> Parcels.trip(p -> { p.writeStrongBinder(calls); p.writeStrongBinder(null); }, p -> (p.readStrongBinder() == calls) + " " + p.readStrongBinder()));
    fact("binder.bundle", () -> { Bundle b = new Bundle(); b.putBinder("b", calls); return b.getBinder("b") == calls; });
    fact("binder.identity", () -> { long token = Binder.clearCallingIdentity(); Binder.restoreCallingIdentity(token); return (Binder.getCallingUid() == android.os.Process.myUid()) + " " + (Binder.getCallingPid() == android.os.Process.myPid()); });
    fact("callbacks", () -> {
      List<String> seen = new ArrayList<>();
      RemoteCallbackList<Calls> list = new RemoteCallbackList<>();
      seen.add("" + list.register(calls, "cookie") + list.register(calls) + list.getRegisteredCallbackCount());
      int n = list.beginBroadcast();
      for (int i = 0; i < n; i++) seen.add(list.getBroadcastItem(i).add(i, 1) + " " + list.getBroadcastCookie(i));
      list.finishBroadcast();
      seen.add("" + list.unregister(calls) + list.unregister(calls));
      list.kill();
      seen.add("" + list.register(calls));
      return seen;
    });
    fact("callbacks.finish", () -> { new RemoteCallbackList<Calls>().finishBroadcast(); return "ok"; });
  }

  /** What only the main thread's queue delivers; ends with the last line. */
  static void messages(Runnable done) {
    Handler handler = new Handler(Looper.getMainLooper()) {
      @Override public void handleMessage(Message m) {
        fact("messenger.message", () -> m.what + " " + m.arg1 + " " + m.obj + " " + (m.replyTo != null) + " " + m.getData().getString("k"));
      }
    };
    Messenger messenger = new Messenger(handler);
    fact("messenger.equal", () -> messenger.equals(new Messenger(messenger.getBinder())) + " " + messenger.equals(new Messenger(handler)) + " " + messenger.equals(new Messenger(new Handler(Looper.getMainLooper()))));
    fact("messenger.send", () -> {
      Message m = Message.obtain(null, 5, 6, 0);
      m.obj = Uri.parse("a:b");
      m.replyTo = messenger;
      m.getData().putString("k", "v");
      ((Messenger) trip(p -> p.writeParcelable(messenger, 0), p -> p.readParcelable(null))).send(m);
      return "sent";
    });
    ResultReceiver receiver = new ResultReceiver(handler) {
      @Override protected void onReceiveResult(int code, Bundle data) { fact("receiver.result", () -> code + " " + data.getInt("v") + " " + (Looper.myLooper() == Looper.getMainLooper())); }
    };
    fact("receiver.send", () -> {
      Bundle b = new Bundle();
      b.putInt("v", 8);
      ResultReceiver copy = (ResultReceiver) trip(p -> p.writeParcelable(receiver, 0), p -> p.readParcelable(ResultReceiver.class.getClassLoader()));
      copy.send(3, b);
      return copy == receiver;
    });
    fact("handler.order", () -> {
      List<String> order = new ArrayList<>();
      Handler h = new Handler(Looper.getMainLooper());
      h.post(() -> order.add("first"));
      h.postAtFrontOfQueue(() -> order.add("front"));
      h.postDelayed(() -> order.add("late"), 30);
      h.postAtTime(() -> order.add("time"), android.os.SystemClock.uptimeMillis() + 10);
      Object token = new Object();
      h.postAtTime(() -> order.add("removed"), token, android.os.SystemClock.uptimeMillis() + 5);
      h.removeCallbacksAndMessages(token);
      h.postDelayed(() -> { fact("handler.ran", () -> order); done.run(); }, 60);
      return h.hasCallbacks(done) + " " + h.hasMessages(3) + " " + h.obtainMessage(9, "o").what;
    });
  }
}
