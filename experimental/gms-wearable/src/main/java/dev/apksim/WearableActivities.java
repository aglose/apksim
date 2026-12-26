package dev.apksim;

import android.app.Application;
import android.content.ActivityNotFoundException;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.Parcel;
import android.os.RemoteException;
import android.os.ResultReceiver;
import com.android.internal.os.IResultReceiver;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.stream.Collectors;

/**
 * Opens an activity on the other node, for {@code RemoteActivityHelper} of androidx.wear's remote-interactions. The
 * helper broadcasts the intent to the companion app, which has the other node open it and answers the helper's receiver.
 * That app is not installed here, so {@link WearablePilot} takes the broadcast.
 */
final class WearableActivities {
  private static final String ACTION_REMOTE_INTENT = "com.google.android.wearable.intent.action.REMOTE_INTENT";
  private static final String EXTRA_INTENT = "com.google.android.wearable.intent.extra.INTENT";
  private static final String EXTRA_NODE_ID = "com.google.android.wearable.intent.extra.NODE_ID";
  private static final String EXTRA_RESULT_RECEIVER = "com.google.android.wearable.intent.extra.RESULT_RECEIVER";
  /** The browser's and the Play Store's: the app may not see either (its {@code <queries>}), but they are there. */
  private static final Set<String> SYSTEM_SCHEMES = Set.of("http", "https", "market");
  // RemoteActivityHelper.RESULT_OK and RESULT_FAILED
  private static final int OK = 0;
  private static final int FAILED = 1;

  private record Request(String node, ResultReceiver receiver) {}

  private final WearablePilot pilot;
  private final AtomicInteger nextId = new AtomicInteger(1);
  private final Map<String, Request> waiting = new ConcurrentHashMap<>();
  private volatile Application app;

  WearableActivities(WearablePilot pilot) {
    this.pilot = pilot;
  }

  /** The app that asks and is asked: a test run's next test has a new one. */
  void of(Application app) {
    this.app = app;
    app.registerReceiver(new BroadcastReceiver() {
      @Override
      public void onReceive(Context context, Intent broadcast) {
        send(broadcast.getParcelableExtra(EXTRA_INTENT, Intent.class), broadcast.getStringExtra(EXTRA_NODE_ID),
            broadcast.getParcelableExtra(EXTRA_RESULT_RECEIVER, ResultReceiver.class));
      }

      // Robolectric's instrumented BroadcastReceiver has this, which javac does not see (as LaunchBroadcasts').
      public Object $$robo$getData() {
        try {
          return BroadcastReceiver.class.getField("__robo_data__").get(this);
        } catch (ReflectiveOperationException e) {
          throw new IllegalStateException(e);
        }
      }
    }, new IntentFilter(ACTION_REMOTE_INTENT), Context.RECEIVER_EXPORTED);
  }

  /** Without a node it is a watch that asks, and means its phone. */
  private void send(Intent intent, String node, ResultReceiver receiver) {
    List<String> peers = pilot.peerIds();
    String target = node != null || peers.isEmpty() ? node : peers.get(0);
    if (intent == null || intent.getData() == null || target == null || !peers.contains(target)) {
      answer(receiver, FAILED);
      return;
    }
    String id = String.valueOf(nextId.getAndIncrement());
    waiting.put(id, new Request(target, receiver));
    boolean sent = pilot.sendToNode(target, "ACT " + target + " " + pilot.nodeId() + " " + id + " "
        + fields(intent));
    if (!sent || !pilot.peerIds().contains(target)) finish(id, target, FAILED);
  }

  /**
   * What crosses: the action, the link and the categories. The helper's documentation has the extras, the package and the
   * component stripped. Not as an intent: URI, which cannot carry every scheme ({@code my_app:} arrives changed).
   */
  private static String fields(Intent intent) {
    Set<String> categories = intent.getCategories() == null ? Set.of() : intent.getCategories();
    return WearablePilot.text(String.valueOf(intent.getAction())) + " " + WearablePilot.text(intent.getDataString()) + " "
        + categories.stream().map(WearablePilot::text).collect(Collectors.joining(","));
  }

  private static Intent intent(String action, String link, String categories) {
    Intent intent = new Intent(WearablePilot.untext(action), Uri.parse(WearablePilot.untext(link)));
    for (String c : categories.split(",")) if (!c.isEmpty()) intent.addCategory(WearablePilot.untext(c));
    return intent;
  }

  /** ACT target source id action link categories, answered by OPENED target source id code. */
  void received(String[] parts) {
    if (parts[0].equals("OPENED")) {
      finish(parts[3], parts[2], Integer.parseInt(parts[4]));
      return;
    }
    Intent intent = intent(parts[4], parts[5], parts[6]);
    new Handler(Looper.getMainLooper()).post(() ->
        pilot.sendToNode(parts[2], "OPENED " + parts[2] + " " + pilot.nodeId() + " " + parts[3] + " " + open(intent)));
  }

  private int open(Intent intent) {
    try {
      List<ResolveInfo> found = app.getPackageManager().queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY);
      ActivityInfo activity = found.stream().map(r -> r.activityInfo).filter(a -> a.exported).findFirst().orElse(null);
      if (activity != null) {
        intent.setClassName(activity.packageName, activity.name);  // else the start could take one that is not exported
      } else if (!SYSTEM_SCHEMES.contains(String.valueOf(intent.getScheme()))) {
        throw new ActivityNotFoundException("no activity that another app may start");
      } else if (!found.isEmpty()) {
        return OK;  // the browser's: started here, it would be the app's own
      }
      app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      return OK;
    } catch (ActivityNotFoundException | SecurityException e) {
      System.err.println("[wearable-pilot] nothing here opens " + intent.getDataString() + ": " + e.getMessage());
      return FAILED;
    }
  }

  void peerDisconnected(String node) {
    waiting.forEach((id, request) -> {
      if (request.node().equals(node)) finish(id, node, FAILED);
    });
  }

  private void finish(String id, String node, int code) {
    Request request = waiting.get(id);
    if (request != null && request.node().equals(node) && waiting.remove(id, request)) answer(request.receiver(), code);
  }

  /**
   * Calls the receiver over its binder. The helper sends a copy of its own that went through a Parcel, and Robolectric's
   * {@code ResultReceiver.send} calls the instance it is given, which for a copy does nothing.
   */
  private static void answer(ResultReceiver receiver, int code) {
    if (receiver == null) return;
    Parcel p = Parcel.obtain();
    try {
      receiver.writeToParcel(p, 0);
      p.setDataPosition(0);
      IResultReceiver.Stub.asInterface(p.readStrongBinder()).send(code, null);
    } catch (RemoteException e) {
      System.err.println("[wearable-pilot] the app is not told what became of its activity: " + e);
    } finally {
      p.recycle();
    }
  }
}
