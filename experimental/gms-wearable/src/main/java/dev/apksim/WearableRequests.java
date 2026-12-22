package dev.apksim;

import static dev.apksim.SafeParcels.writeByteArrayField;
import static dev.apksim.SafeParcels.writeIntField;

import android.content.ComponentName;
import android.net.Uri;
import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

/**
 * {@code MessageClient.sendRequest} for {@link WearablePilot}: a message the other node's app answers, from an
 * {@code RpcService} it added or from {@code WearableListenerService.onRequest}.
 */
final class WearableRequests {
  private static final String ACTION_REQUEST_RECEIVED = "com.google.android.gms.wearable.REQUEST_RECEIVED";
  private static final int LISTENER_ON_REQUEST_RECEIVED = 13;
  private static final int CB_ON_RPC_RESPONSE = 34;
  private static final String RESPONSE_DESCRIPTOR = "com.google.android.gms.wearable.internal.IRpcResponseCallback";

  private static final int STATUS_TIMEOUT = 15;
  private static final long TIMEOUT_MS = 60_000;

  private final WearablePilot pilot;
  /** The app's own requests without an answer yet, by id. */
  private final Map<Integer, IBinder> waiting = new ConcurrentHashMap<>();
  /** Requests this node's app has been given and not answered. */
  private final AtomicInteger answering = new AtomicInteger();

  WearableRequests(WearablePilot pilot) {
    this.pilot = pilot;
  }

  /** A request no one answers, or whose service fails, ends in a timeout after a minute, as on a device. */
  void send(IBinder cb, String target, String path, byte[] payload) {
    if (target == null || !target.equals(pilot.nodeId()) && !pilot.peerIds().contains(target)) {
      System.err.println("[wearable-pilot] sendRequest to " + target + ", which is not connected: as on a device, its task never ends");
      return;
    }
    int id = pilot.nextRequestId();
    waiting.put(id, cb);
    pilot.later(TIMEOUT_MS, () -> finish(id, STATUS_TIMEOUT, null));
    if (target.equals(pilot.nodeId())) {
      answer(target, id, path, payload, bytes -> finish(id, 0, bytes));
    } else {
      pilot.sendToNode(target, "REQ " + target + " " + pilot.nodeId() + " " + id + " " + WearablePilot.text(path) + " "
          + Base64.getEncoder().encodeToString(payload));
    }
  }

  private void finish(int id, int status, byte[] data) {
    IBinder cb = waiting.remove(id);
    if (cb == null) return;
    pilot.callback(cb, CB_ON_RPC_RESPONSE, p -> {
      writeIntField(p, 1, status);
      writeIntField(p, 2, id);
      writeByteArrayField(p, 3, data);
    });
  }

  /** A peer's line for this node, split at its spaces: REQ target source id path data, or RSP target source id data. */
  void received(String[] words) {
    String source = words[2];
    int id = Integer.parseInt(words[3]);
    if (words[0].equals("RSP")) {
      finish(id, 0, words.length < 5 ? new byte[0] : Base64.getDecoder().decode(words[4]));
      return;
    }
    byte[] payload = words.length < 6 ? new byte[0] : Base64.getDecoder().decode(words[5]);
    answer(source, id, WearablePilot.untext(words[4]), payload, bytes ->
        pilot.sendToNode(source, "RSP " + source + " " + pilot.nodeId() + " " + id + " " + Base64.getEncoder().encodeToString(bytes)));
  }

  boolean answering() {
    return answering.get() > 0;
  }

  /**
   * Asks the app's own RpcServices, then its services for requests, then those for messages at the path (which Play
   * services asks too), until one answers.
   */
  private void answer(String source, int id, String path, byte[] payload, Consumer<byte[]> reply) {
    Uri uri = WearablePilot.uri(source, path);
    AtomicBoolean done = new AtomicBoolean();
    answering.incrementAndGet();
    Runnable end = () -> {
      if (done.compareAndSet(false, true)) answering.decrementAndGet();
    };
    pilot.later(TIMEOUT_MS, end);
    pilot.onDeliveryThread(() -> {
      List<Consumer<Consumer<IBinder>>> handlers = new ArrayList<>();
      for (IBinder listener : pilot.listeners(ACTION_REQUEST_RECEIVED, uri, null)) handlers.add(call -> call.accept(listener));
      Set<ComponentName> services = pilot.services().matching(ACTION_REQUEST_RECEIVED, uri);
      services.addAll(pilot.services().matching(WearablePilot.ACTION_MESSAGE_RECEIVED, uri));
      for (ComponentName service : services) handlers.add(call -> pilot.services().call(service, call));
      ask(handlers, 0, source, id, path, payload, bytes -> {
        end.run();
        if (bytes != null) reply.accept(bytes);
        else System.err.println("[wearable-pilot] no one answered the request " + path + " from " + source);
      });
    });
  }

  /** {@code reply} gets the first answer, or null when there is none. */
  private void ask(List<Consumer<Consumer<IBinder>>> handlers, int next, String source, int id, String path, byte[] payload,
      Consumer<byte[]> reply) {
    if (next == handlers.size()) {
      reply.accept(null);
      return;
    }
    IBinder response = new Binder() {
      private final AtomicBoolean answered = new AtomicBoolean();

      @Override
      protected boolean onTransact(int code, Parcel data, Parcel out, int flags) throws android.os.RemoteException {
        if (code != IBinder.FIRST_CALL_TRANSACTION) return super.onTransact(code, data, out, flags);
        data.enforceInterface(RESPONSE_DESCRIPTOR);
        boolean handled = data.readInt() != 0;
        byte[] bytes = data.createByteArray();
        if (!answered.compareAndSet(false, true)) return true;
        if (handled) reply.accept(bytes == null ? new byte[0] : bytes);
        else pilot.onDeliveryThread(() -> ask(handlers, next + 1, source, id, path, payload, reply));
        return true;
      }
    };
    handlers.get(next).accept(binder -> pilot.callListener(binder, "request " + path, LISTENER_ON_REQUEST_RECEIVED, p -> {
      WearablePilot.writeMessage(p, id, path, payload, source);
      p.writeStrongBinder(response);
    }));
  }
}
