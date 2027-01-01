package dev.apksim.tilehost;

import android.annotation.SuppressLint;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.graphics.Rect;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Parcel;
import android.support.wearable.complications.ComplicationData;
import android.util.Log;
import androidx.wear.watchface.control.IInteractiveWatchFace;
import androidx.wear.watchface.control.IPendingInteractiveWatchFace;
import androidx.wear.watchface.control.IWatchFaceControlService;
import androidx.wear.watchface.control.data.CrashInfoParcel;
import androidx.wear.watchface.control.data.WallpaperInteractiveWatchFaceInstanceParams;
import androidx.wear.watchface.data.ComplicationStateWireFormat;
import androidx.wear.watchface.data.DeviceConfig;
import androidx.wear.watchface.data.IdAndComplicationDataWireFormat;
import androidx.wear.watchface.data.IdAndComplicationStateWireFormat;
import androidx.wear.watchface.data.WatchUiState;
import androidx.wear.watchface.style.data.DoubleRangeUserStyleSettingWireFormat;
import androidx.wear.watchface.style.data.LongRangeUserStyleSettingWireFormat;
import androidx.wear.watchface.style.data.OptionWireFormat;
import androidx.wear.watchface.style.data.UserStyleSchemaWireFormat;
import androidx.wear.watchface.style.data.UserStyleSettingWireFormat;
import androidx.wear.watchface.style.data.UserStyleWireFormat;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/**
 * What a watch's system UI tells a watch face besides where to draw: whether the watch is ambient, taps, the data of its
 * complications and the user's style, over the {@code IWatchFaceControlService} AIDL of the app that has the face.
 *
 * <p>The face answers on the main thread and lets the caller wait for it, so its calls are made from a thread of this
 * class, as from another process. The runtime makes one by reflection and calls the public methods, on the main thread.
 */
@SuppressLint("RestrictedApi")
public final class FaceClient {
  private static final int FILTER_ALL = 1;  // NotificationManager.INTERRUPTION_FILTER_ALL

  private final Context context;
  private final Runnable changed;
  private final Consumer<String> failed;
  private final Handler main = new Handler(Looper.getMainLooper());
  /** One thread, which ends when it has had nothing to do: a face may still arrive after {@link #close}, so this is never shut down. */
  private final ThreadPoolExecutor calls = new ThreadPoolExecutor(1, 1, 5, TimeUnit.SECONDS, new LinkedBlockingQueue<>(), r -> {
    Thread t = new Thread(r, "apksim-watch-face");
    t.setDaemon(true);
    return t;
  });
  private ServiceConnection connection;
  private volatile boolean closed;
  /** The face, once its engine has made it. */
  private volatile IInteractiveWatchFace face;
  /** The id of the instance, which a change of style replaces. */
  private String id;
  private int styles;
  private boolean ambient;
  private List<IdAndComplicationStateWireFormat> slots = List.of();
  private List<UserStyleSettingWireFormat> settings = List.of();
  private final Map<String, byte[]> style = new LinkedHashMap<>();
  private final Map<Integer, ComplicationData> data = new LinkedHashMap<>();

  /** CHANGED runs on the main thread when the face is there, and when its slots have changed; FAILED hears why not. */
  public FaceClient(Context context, Runnable changed, Consumer<String> failed) {
    calls.allowCoreThreadTimeOut(true);
    this.context = context;
    this.changed = changed;
    this.failed = failed;
  }

  /**
   * Asks the control service of PACKAGE for the face its next wallpaper engine makes. ATTACH is then run on the main thread
   * and has to make that engine. FORMAT is the package of a face in the Watch Face Format that the engine is to draw, or
   * null. False if PACKAGE has no such service.
   */
  public boolean bind(String pkg, String format, String id, boolean ambient, boolean burnIn, boolean lowBit, Runnable attach) {
    this.id = id;
    this.ambient = ambient;
    connection = new ServiceConnection() {
      private boolean asked;

      @Override
      public void onServiceConnected(ComponentName name, IBinder binder) {
        if (asked) return;
        asked = true;
        IWatchFaceControlService control = IWatchFaceControlService.Stub.asInterface(binder);
        // What a preview shows: ten past ten.
        DeviceConfig device = new DeviceConfig(lowBit, burnIn, 36_600_000, 36_600_000);
        WallpaperInteractiveWatchFaceInstanceParams params = new WallpaperInteractiveWatchFaceInstanceParams(
            id, device, new WatchUiState(ambient, FILTER_ALL), new UserStyleWireFormat(Map.of()), List.of(), format, null);
        call(() -> {
          if (closed) return;
          IInteractiveWatchFace there = control.getOrCreateInteractiveWatchFace(params, new IPendingInteractiveWatchFace.Stub() {
            @Override
            public int getApiVersion() {
              return IPendingInteractiveWatchFace.API_VERSION;
            }

            @Override
            public void onInteractiveWatchFaceCreated(IInteractiveWatchFace made) {
              execute(() -> made(made));  // also after close(), to release it
            }

            @Override
            public void onInteractiveWatchFaceCrashed(CrashInfoParcel crash) {
              fail(crash.crashInfo.exceptionClassName + ": " + crash.crashInfo.exceptionMessage);
            }
          });
          if (there != null) made(there);
          else main.post(attach);
        });
      }

      @Override
      public void onServiceDisconnected(ComponentName name) {}
    };
    Intent intent = new Intent("com.google.android.wearable.action.WATCH_FACE_CONTROL").setPackage(pkg);
    if (context.bindService(intent, connection, Context.BIND_AUTO_CREATE)) return true;
    connection = null;
    return false;
  }

  /** On the thread of the calls, as is the release in {@link #close}: the one that comes last finds the face. */
  private void made(IInteractiveWatchFace made) throws Exception {
    if (closed) {
      release(made);
      return;
    }
    face = made;
    UserStyleSchemaWireFormat schema = made.getUserStyleSchema();
    main.post(() -> {
      settings = schema == null || schema.mSchema == null ? List.of() : schema.mSchema;
      // What was asked for while the face was being made.
      ambient(ambient);
      sendData();
      readSlots();
    });
  }

  /** The slots as they are now: a style may move them, or switch some off. */
  private void readSlots() {
    call(() -> {
      IInteractiveWatchFace f = face;
      List<IdAndComplicationStateWireFormat> now = f == null ? null : f.getComplicationDetails();
      main.post(() -> {
        if (closed) return;
        if (now != null) slots = now;
        changed.run();
      });
    });
  }

  public void ambient(boolean on) {
    ambient = on;
    send(f -> f.setWatchUiState(new WatchUiState(on, FILTER_ALL)));
  }

  /** An ambient face draws once a minute, when it is told to. */
  public void tick() {
    send(IInteractiveWatchFace::ambientTickUpdate);
  }

  /** TYPE as IInteractiveWatchFace has them: down 0, cancel 1, up 2. */
  public void touch(int x, int y, int type) {
    send(f -> f.sendTouchEvent(x, y, type));
  }

  public int[] slots() {
    return slots.stream().mapToInt(IdAndComplicationStateWireFormat::getId).toArray();
  }

  /** The numbers of the types SLOT takes, the best first. */
  public int[] types(int slot) {
    for (IdAndComplicationStateWireFormat s : slots) if (s.getId() == slot) return s.getComplicationState().getSupportedTypes();
    return new int[0];
  }

  /** The app's own sources that SLOT asks for until the user chooses. */
  public List<ComponentName> defaults(int slot) {
    for (IdAndComplicationStateWireFormat s : slots) {
      List<ComponentName> wanted = s.getId() == slot ? s.getComplicationState().getDefaultDataSourcesToTry() : null;
      if (wanted != null) return wanted;
    }
    return List.of();
  }

  /** The numbers of the types that go with {@link #defaults}: 0 or 1, no type, where the face names none. */
  public int[] defaultTypes(int slot) {
    int[] types = new int[defaults(slot).size()];
    for (IdAndComplicationStateWireFormat s : slots) {
      if (s.getId() != slot) continue;
      ComplicationStateWireFormat state = s.getComplicationState();
      if (types.length > 0) types[0] = state.getPrimaryDataSourceDefaultType();
      if (types.length > 1) types[1] = state.getSecondaryDataSourceDefaultType();
    }
    return types;
  }

  /** The watch's own source that SLOT asks for when it has none of {@link #defaults}, as SystemDataSources numbers them, and its type. */
  public int[] systemDefault(int slot) {
    for (IdAndComplicationStateWireFormat s : slots) {
      ComplicationStateWireFormat state = s.getComplicationState();
      if (s.getId() == slot) return new int[] {state.getFallbackSystemProvider(), state.getDefaultDataSourceType()};
    }
    return new int[2];
  }

  /** Where SLOT is on the screen, or null for one that the style has switched off. */
  public Rect bounds(int slot) {
    for (IdAndComplicationStateWireFormat s : slots) {
      ComplicationStateWireFormat state = s.getComplicationState();
      if (s.getId() == slot && state.isEnabled()) return state.getBounds();
    }
    return null;
  }

  /** What SLOT shows: a ComplicationData as in a parcel, or null for nothing. */
  public void data(int slot, Parcel in) {
    data.put(slot, in == null ? new ComplicationData.Builder(ComplicationData.TYPE_EMPTY).build()
        : ComplicationData.CREATOR.createFromParcel(in));
    sendData();
  }

  private void sendData() {
    List<IdAndComplicationDataWireFormat> all = new ArrayList<>();
    data.forEach((slot, d) -> all.add(new IdAndComplicationDataWireFormat(slot, d)));
    if (!all.isEmpty()) send(f -> f.updateComplicationData(all));
  }

  /** The settings, as {@code color=red|green*|blue}, the chosen option starred, and a range as {@code width=0.1..1.0,0.4}. */
  public String style() {
    StringBuilder b = new StringBuilder();
    for (UserStyleSettingWireFormat s : settings) {
      b.append(b.length() == 0 ? "" : " ").append(s.mId).append('=');
      byte[] chosen = style.getOrDefault(s.mId, s.mOptions.isEmpty() ? null : s.mOptions.get(s.mDefaultOptionIndex).mId);
      if (range(s)) {
        // Its options are the least, the default and the greatest, and the default is left out where it is one of them.
        b.append(number(s, s.mOptions.get(0).mId)).append("..").append(number(s, s.mOptions.get(s.mOptions.size() - 1).mId))
            .append(",").append(number(s, chosen));
        continue;
      }
      for (int i = 0; i < s.mOptions.size(); i++) {
        byte[] option = s.mOptions.get(i).mId;
        b.append(i == 0 ? "" : "|").append(name(option)).append(Arrays.equals(option, chosen) ? "*" : "");
      }
    }
    return b.toString();
  }

  /** Chooses OPTION for SETTING, by the names {@link #style()} gives. What is wrong, or null. */
  public String choose(String setting, String option) {
    for (UserStyleSettingWireFormat s : settings) {
      if (!s.mId.equals(setting)) continue;
      byte[] chosen = null;
      if (range(s)) {
        try {
          chosen = s instanceof LongRangeUserStyleSettingWireFormat ? ByteBuffer.allocate(8).putLong(Long.parseLong(option)).array()
              : ByteBuffer.allocate(8).putDouble(Double.parseDouble(option)).array();
        } catch (NumberFormatException e) {
          return setting + " takes a number";
        }
        double wanted = Double.parseDouble(option);
        if (wanted < number(s, s.mOptions.get(0).mId).doubleValue()
            || wanted > number(s, s.mOptions.get(s.mOptions.size() - 1).mId).doubleValue()) return option + " is out of the range of " + setting;
      } else {
        for (OptionWireFormat o : s.mOptions) if (name(o.mId).equals(option)) chosen = o.mId;
      }
      if (chosen != null) {
        style.put(setting, chosen);
        String next = id.replaceAll("#\\d+$", "") + "#" + ++styles;
        id = next;
        UserStyleWireFormat all = new UserStyleWireFormat(new LinkedHashMap<>(style));
        send(f -> f.updateWatchfaceInstance(next, all));
        // The new instance begins with empty slots.
        sendData();
        readSlots();
        return null;
      }
      return setting + " has no option " + option;
    }
    return "the face has no setting " + setting;
  }

  private static boolean range(UserStyleSettingWireFormat s) {
    return s instanceof LongRangeUserStyleSettingWireFormat || s instanceof DoubleRangeUserStyleSettingWireFormat;
  }

  private static Number number(UserStyleSettingWireFormat s, byte[] option) {
    ByteBuffer b = ByteBuffer.wrap(option);
    return s instanceof LongRangeUserStyleSettingWireFormat ? (Number) b.getLong() : (Number) b.getDouble();
  }

  /** An option's id is its name, but for a boolean, one byte that is 0 or 1, and for a value of the face's own such as a picture. */
  private static String name(byte[] option) {
    if (option.length == 1 && option[0] <= 1) return option[0] == 1 ? "true" : "false";
    for (byte b : option) if (b >= 0 && b < ' ') return "(" + option.length + " bytes)";
    return new String(option, StandardCharsets.UTF_8);
  }

  public void close() {
    closed = true;
    execute(() -> {
      IInteractiveWatchFace f = face;
      face = null;
      if (f != null) release(f);
    });
    if (connection != null) context.unbindService(connection);
    connection = null;
  }

  /** A face whose engine is destroyed by now has nothing left to release, and throws. */
  private static void release(IInteractiveWatchFace face) {
    try {
      face.release();
    } catch (Exception | LinkageError e) {
      Log.w("FaceClient", "releasing the face", e);
    }
  }

  private interface Call {
    void run() throws Exception;
  }

  private interface FaceCall {
    void run(IInteractiveWatchFace face) throws Exception;
  }

  private void send(FaceCall c) {
    if (face == null) return;
    call(() -> {
      IInteractiveWatchFace f = face;
      if (f != null && !closed) c.run(f);
    });
  }

  private void call(Call c) {
    if (!closed) execute(c);
  }

  private void execute(Call c) {
    calls.execute(() -> {
      try {
        c.run();
      } catch (Exception | LinkageError e) {
        Log.e("FaceClient", "the watch face", e);
        fail(e.toString());
      }
    });
  }

  private void fail(String why) {
    main.post(() -> {
      if (!closed) failed.accept(why);
    });
  }
}
