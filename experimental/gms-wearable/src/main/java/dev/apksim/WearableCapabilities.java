package dev.apksim;

import static dev.apksim.SafeParcels.beginSafeParcel;
import static dev.apksim.SafeParcels.finishSafeParcel;
import static dev.apksim.SafeParcels.writeIntField;
import static dev.apksim.SafeParcels.writeListField;
import static dev.apksim.SafeParcels.writeParcelableField;
import static dev.apksim.SafeParcels.writeStringField;

import android.app.Application;
import android.content.res.Resources;
import android.os.IBinder;
import android.os.Parcel;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * {@code CapabilityClient} for {@link WearablePilot}: what this node's app can do (its {@code android_wear_capabilities}
 * resource, and what it adds and removes as it runs), and what the connected peers' apps have said they can.
 */
final class WearableCapabilities {
  static final String ACTION_CAPABILITY_CHANGED = "com.google.android.gms.wearable.CAPABILITY_CHANGED";

  // IWearableCallbacks
  private static final int CB_ON_GET_CAPABILITY = 22;
  private static final int CB_ON_GET_ALL_CAPABILITIES = 23;
  private static final int CB_ON_ADD_LOCAL_CAPABILITY = 26;
  private static final int CB_ON_REMOVE_LOCAL_CAPABILITY = 27;
  // IWearableListener
  private static final int LISTENER_ON_CONNECTED_CAPABILITY_CHANGED = 8;

  private static final int STATUS_DUPLICATE_CAPABILITY = 4006;
  private static final int STATUS_UNKNOWN_CAPABILITY = 4007;

  private final WearablePilot pilot;
  /** This node's names. Guards itself and {@link #ofPeers}, and so the order of the lines and events. */
  private final Set<String> local = new LinkedHashSet<>();
  private final Map<String, Set<String>> ofPeers = new LinkedHashMap<>();

  WearableCapabilities(WearablePilot pilot, Application app) {
    this.pilot = pilot;
    Resources resources = app.getResources();
    int id = resources.getIdentifier("android_wear_capabilities", "array", app.getPackageName());
    if (id != 0) local.addAll(List.of(resources.getStringArray(id)));
  }

  // The app's calls. Play services' filters all and reachable are the same here: a node is known while it is connected.

  void get(IBinder cb, String name) {
    List<String> nodes = nodesWith(name);
    pilot.callback(cb, CB_ON_GET_CAPABILITY, p -> {
      writeIntField(p, 2, 0);
      writeParcelableField(p, 3, out -> writeCapability(out, name, nodes));
    });
  }

  void getAll(IBinder cb) {
    Map<String, List<String>> all = new LinkedHashMap<>();
    synchronized (local) {
      Set<String> names = new LinkedHashSet<>(local);
      ofPeers.values().forEach(names::addAll);
      for (String name : names) all.put(name, nodesWith(name));
    }
    pilot.callback(cb, CB_ON_GET_ALL_CAPABILITIES, p -> {
      writeIntField(p, 2, 0);
      writeListField(p, 3, List.copyOf(all.keySet()), (out, name) -> writeCapability(out, name, all.get(name)));
    });
  }

  void add(IBinder cb, String name) {
    boolean added;
    synchronized (local) {
      added = !name.isEmpty() && local.add(name);
      if (added) tellPeers();
    }
    pilot.callback(cb, CB_ON_ADD_LOCAL_CAPABILITY, p -> writeIntField(p, 2, added ? 0 : STATUS_DUPLICATE_CAPABILITY));
  }

  void remove(IBinder cb, String name) {
    boolean removed;
    synchronized (local) {
      removed = local.remove(name);
      if (removed) tellPeers();
    }
    pilot.callback(cb, CB_ON_REMOVE_LOCAL_CAPABILITY, p -> writeIntField(p, 2, removed ? 0 : STATUS_UNKNOWN_CAPABILITY));
  }

  /** The nodes that have it, this one among them, as Play services answers. */
  private List<String> nodesWith(String name) {
    List<String> nodes = new ArrayList<>();
    synchronized (local) {
      if (local.contains(name)) nodes.add(pilot.nodeId());
      ofPeers.forEach((peer, names) -> {
        if (names.contains(name)) nodes.add(peer);
      });
    }
    return nodes;
  }

  // The peers: CAP target source name,...

  private void tellPeers() {
    for (String peer : pilot.peerIds()) peerConnected(peer);
  }

  void peerConnected(String peer) {
    synchronized (local) {
      List<String> names = new ArrayList<>();
      for (String name : local) names.add(Base64.getEncoder().encodeToString(name.getBytes(StandardCharsets.UTF_8)));
      pilot.sendToNode(peer, "CAP " + peer + " " + pilot.nodeId() + " " + (names.isEmpty() ? "-" : String.join(",", names)));
    }
  }

  void peerDisconnected(String peer) {
    peerHas(peer, Set.of());
  }

  /** A peer's line for this node, split at its spaces. */
  void received(String[] words) {
    Set<String> names = new LinkedHashSet<>();
    if (!words[3].equals("-")) {
      for (String name : words[3].split(",")) names.add(new String(Base64.getDecoder().decode(name), StandardCharsets.UTF_8));
    }
    peerHas(words[2], names);
  }

  private void peerHas(String peer, Set<String> names) {
    synchronized (local) {
      Set<String> before = names.isEmpty() ? ofPeers.remove(peer) : ofPeers.put(peer, names);
      Set<String> changed = new LinkedHashSet<>(names);
      if (before != null) {
        changed.removeAll(before);
        for (String name : before) if (!names.contains(name)) changed.add(name);
      }
      for (String name : changed) {
        List<String> nodes = nodesWith(name);
        pilot.deliver(ACTION_CAPABILITY_CHANGED, WearablePilot.uri("*", "/" + name),
            LISTENER_ON_CONNECTED_CAPABILITY_CHANGED, p -> {
              p.writeInt(1);
              writeCapability(p, name, nodes);
            });
      }
    }
  }

  /** CapabilityInfoParcelable. */
  private void writeCapability(Parcel p, String name, List<String> nodes) {
    int hdr = beginSafeParcel(p);
    writeStringField(p, 2, name);
    writeListField(p, 3, nodes, pilot::writeNode);
    finishSafeParcel(p, hdr);
  }
}
