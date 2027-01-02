package pilot;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Consumer;

/** The unpaired Data Layer. No socket, peer, or access to the host's Bluetooth stack. */
public final class Wearable extends PlayServices implements dev.apksim.plugin.PortablePlugin.Endpoint {
  private static final String WEAR = GMS + ".wearable.";
  private static final String INTERNAL = WEAR + "internal.";
  private static final String NODE = "local-1";
  private static final String ACTION = WEAR + "MESSAGE_RECEIVED";
  private final AtomicInteger ids = new AtomicInteger();
  private final Map<RemoteBinder, List<IntentFilterSpec>> listeners = new ConcurrentHashMap<>();

  @Override public void install(Registry registry) {
    register(registry, WEAR + "BIND", WEAR + "service.WearableService", broker(this, Wearable::features));
  }

  @Override public void close() { listeners.clear(); }

  private static void features(Output out) {
    object(out, p -> field(p, 2, list -> {
      list.writeInt(3);
      for (String name : List.of("wear3_oem_companion", "wear_get_node_id", "wearable_services")) {
        sized(list, item -> object(item, f -> {
          string(f, 1, name);
          number(f, 2, 1);
          field(f, 3, version -> version.writeLong(1));
        }));
      }
    }));
  }

  private static void callback(RemoteBinder cb, int code, Consumer<Output> response) {
    send(cb, code, p -> {
      p.writeInterfaceToken(INTERNAL + "IWearableCallbacks");
      p.writeInt(1);
      object(p, response);
    });
  }

  @Override public String interfaceDescriptor() { return INTERNAL + "IWearableService"; }

  @Override public boolean transact(int code, Input in, Output out, int flags) {
    in.enforceInterface(interfaceDescriptor());
    RemoteBinder cb = in.readStrongBinder();
    switch (code) {
      case 14 -> callback(cb, 9, p -> {
        number(p, 2, 0);
        field(p, 3, item -> object(item, node -> {
          string(node, 2, NODE);
          string(node, 3, "apksim " + host.deviceKind());
          number(node, 4, 0);
          number(node, 5, 1);
        }));
      });
      case 15 -> callback(cb, 10, p -> {
        number(p, 2, 0);
        field(p, 3, nodes -> nodes.writeInt(0));
      });
      case 12, 59 -> {
        String target = in.readString(), path = in.readString();
        byte[] bytes = in.readByteArray();
        int id = ids.incrementAndGet();
        int status = bytes != null && bytes.length > 1040160 ? 8 : NODE.equals(target) ? 0 : 4000;
        if (status == 0) host.postMain(() -> deliver(id, path, bytes == null ? new byte[0] : bytes));
        callback(cb, 7, p -> {
          number(p, 2, status);
          number(p, 3, status == 0 ? id : -1);
        });
      }
      case 16, 17 -> {
        RemoteBinder[] listener = new RemoteBinder[1];
        List<IntentFilterSpec> filters = new ArrayList<>();
        if (in.readInt() != 0) fields(in, (tag, end) -> {
          if (tag == 2) listener[0] = in.readStrongBinder();
          if (tag == 3) {
            int count = in.readInt();
            if (count > (end - in.dataPosition()) / 4) throw new IllegalArgumentException("Invalid filter list");
            for (int i = 0; i < count; i++) if (in.readInt() != 0) filters.add(in.readIntentFilter());
          }
        });
        if (listener[0] != null) {
          if (code == 16) listeners.put(listener[0], filters);
          else listeners.remove(listener[0]);
        }
        callback(cb, 11, p -> { number(p, 1, 0); number(p, 1000, 1); });
      }
      case 63, 67 -> callback(cb, code == 63 ? 37 : 39, p -> number(p, 2, code == 63 ? 10 : 13));
      default -> { return false; }
    }
    if (out != null) out.writeNoException();
    return true;
  }

  private void deliver(int id, String path, byte[] payload) {
    String uri = "wear://" + NODE + path.replace(" ", "%20");
    host.runWithCallingUid(UID, () -> listeners.forEach((listener, filters) -> {
      if (filters.stream().noneMatch(f -> f.matches(ACTION, uri))) return;
      try {
        listener.transactOneway(2, p -> {
          p.writeInterfaceToken(INTERNAL + "IWearableListener");
          p.writeInt(1);
          object(p, m -> {
            number(m, 2, id);
            string(m, 3, path);
            field(m, 4, b -> b.writeByteArray(payload));
            string(m, 5, NODE);
          });
        });
      } catch (IOException e) { throw new UncheckedIOException(e); }
    }));
  }
}
