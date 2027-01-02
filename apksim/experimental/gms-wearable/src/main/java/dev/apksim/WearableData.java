package dev.apksim;

import static dev.apksim.SafeParcels.beginField;
import static dev.apksim.SafeParcels.beginSafeParcel;
import static dev.apksim.SafeParcels.finishField;
import static dev.apksim.SafeParcels.finishSafeParcel;
import static dev.apksim.SafeParcels.writeByteArrayField;
import static dev.apksim.SafeParcels.writeIntField;
import static dev.apksim.SafeParcels.writeParcelableField;
import static dev.apksim.SafeParcels.writeStringField;

import android.database.CursorWindow;
import android.net.Uri;
import android.os.Bundle;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.Parcelable;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

/**
 * {@code DataClient} for {@link WearablePilot}: this node's data items with their assets, and copies of its peers'.
 *
 * <p>A put or delete goes to every connected peer, and a peer that connects gets all of this node's items, with a list
 * of them so that it drops those deleted while it was away. As in Play services, a put that changes nothing is not an
 * event, and an item or status the app sees is the one measured on Wear OS 5.1 and 6.0 (docs/internals/wearable.md).
 */
final class WearableData {
  static final String ACTION_DATA_CHANGED = "com.google.android.gms.wearable.DATA_CHANGED";

  // IWearableCallbacks
  private static final int CB_ON_PUT_DATA = 3;
  private static final int CB_ON_GET_DATA_ITEM = 4;
  static final int CB_ON_DATA_ITEMS = 5;
  private static final int CB_ON_DELETE_DATA_ITEMS = 6;
  private static final int CB_ON_GET_FD_FOR_ASSET = 8;
  // IWearableListener
  private static final int LISTENER_ON_DATA_CHANGED = 1;

  private static final int STATUS_INTERNAL_ERROR = 8;
  private static final int STATUS_ERROR = 13;
  private static final int STATUS_DATA_ITEM_TOO_LARGE = 4003;
  private static final int STATUS_ASSET_UNAVAILABLE = 4005;

  /** The largest item Play services takes. */
  private static final int MAX_ITEM_BYTES = 102_384;
  /** Room for the largest item's row beside others: a window that is full is followed by another. */
  private static final int WINDOW_BYTES = 1 << 20;

  private static final int TYPE_CHANGED = 1;
  private static final int TYPE_DELETED = 2;
  private static final int FILTER_PREFIX = 1;
  private static final String[] COLUMNS = {"path", "data", "event_type", "asset_key", "asset_id"};

  /** An item: its {@code wear://node/path} URI, its bytes (or null), and the asset id for each asset key. */
  private record Item(Uri uri, byte[] data, Map<String, String> assets) {
    boolean sameContents(Item other) {
      return Arrays.equals(data, other.data) && assets.equals(other.assets);
    }
  }

  private final WearablePilot pilot;
  private final ClassLoader appClasses;
  /** By URI. Guarded by itself, as is the order in which changes are sent to the peers and the listeners. */
  private final Map<String, Item> items = new LinkedHashMap<>();
  /** Every asset's bytes by its id, kept until the process ends: an app may still read a replaced item's asset. */
  private final Map<String, byte[]> assetBytes = new ConcurrentHashMap<>();

  WearableData(WearablePilot pilot, ClassLoader appClasses) {
    this.pilot = pilot;
    this.appClasses = appClasses;
  }

  // The app's calls

  void put(IBinder cb, SafeParcels.Fields request) throws IOException {
    Uri requested = request.parcelable(2, Uri.CREATOR);
    byte[] data = request.bytes(5);
    Map<String, String> assets = readAssets(request.bundle(4, appClasses));
    if (data != null && data.length > MAX_ITEM_BYTES) {
      pilot.callback(cb, CB_ON_PUT_DATA, p -> writeIntField(p, 2, STATUS_DATA_ITEM_TOO_LARGE));
      return;
    }
    Item item = new Item(WearablePilot.uri(pilot.nodeId(), requested.getPath()), data, assets);
    synchronized (items) {
      Item before = items.get(item.uri.toString());
      if (before == null || !before.sameContents(item)) {
        items.put(item.uri.toString(), item);
        String line = putLine(item);
        for (String peer : pilot.peerIds()) pilot.sendToNode(peer, "PUT " + peer + line);
        changed(item, TYPE_CHANGED);
      }
    }
    pilot.callback(cb, CB_ON_PUT_DATA, p -> {
      writeIntField(p, 2, 0);
      writeParcelableField(p, 3, out -> writeItem(out, item));
    });
  }

  void get(IBinder cb, Uri uri) {
    String host = uri == null ? null : uri.getHost();
    boolean oneNode = uri != null && "wear".equals(uri.getScheme()) && host != null && !host.isEmpty() && !host.equals("*");
    List<Item> found = oneNode ? find(uri, 0) : List.of();
    pilot.callback(cb, CB_ON_GET_DATA_ITEM, p -> {
      writeIntField(p, 2, oneNode ? 0 : STATUS_ERROR);
      if (!found.isEmpty()) writeParcelableField(p, 3, out -> writeItem(out, found.get(0)));
    });
  }

  /** The items matching {@code uri}, or all for null. */
  void list(IBinder cb, Uri uri, int filterType) {
    boolean valid = uri == null || "wear".equals(uri.getScheme());
    List<Item> found = valid ? find(uri, filterType) : List.of();
    pilot.callback(cb, CB_ON_DATA_ITEMS, p -> writeHolder(p, found, TYPE_CHANGED, valid ? 0 : STATUS_INTERNAL_ERROR));
  }

  /** Deletes matching items, a peer's too, here and on the peers. */
  void delete(IBinder cb, Uri uri, int filterType) {
    if (uri != null && !"wear".equals(uri.getScheme())) {
      pilot.callback(cb, CB_ON_DELETE_DATA_ITEMS, p -> writeIntField(p, 2, STATUS_INTERNAL_ERROR));
      return;
    }
    List<Item> removed;
    synchronized (items) {
      removed = find(uri, filterType);
      for (Item item : removed) {
        items.remove(item.uri.toString());
        String line = " " + pilot.nodeId() + " " + text(item.uri.toString());
        for (String peer : pilot.peerIds()) pilot.sendToNode(peer, "DEL " + peer + line);
        changed(item, TYPE_DELETED);
      }
    }
    pilot.callback(cb, CB_ON_DELETE_DATA_ITEMS, p -> {
      writeIntField(p, 2, 0);
      writeIntField(p, 3, removed.size());
    });
  }

  void assetFd(IBinder cb, String id) throws IOException {
    byte[] bytes = id == null ? null : assetBytes.get(id);
    if (bytes == null) {
      pilot.callback(cb, CB_ON_GET_FD_FOR_ASSET, p -> writeIntField(p, 2, STATUS_ASSET_UNAVAILABLE));
      return;
    }
    File file = File.createTempFile("wearable-asset", null);
    try {
      Files.write(file.toPath(), bytes);
      try (ParcelFileDescriptor fd = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)) {
        pilot.callback(cb, CB_ON_GET_FD_FOR_ASSET, p -> {
          writeIntField(p, 2, 0);
          writeParcelableField(p, 3, out -> fd.writeToParcel(out, 0));
        });
      }
    } finally {
      file.delete();  // the app's descriptor keeps the bytes
    }
  }

  private List<Item> find(Uri uri, int filterType) {
    List<Item> found = new ArrayList<>();
    synchronized (items) {
      for (Item item : items.values()) if (uri == null || matches(uri, filterType, item.uri)) found.add(item);
    }
    return found;
  }

  private static boolean matches(Uri filter, int filterType, Uri item) {
    String host = filter.getHost();
    if (host != null && !host.isEmpty() && !host.equals("*") && !host.equals(item.getHost())) return false;
    String path = filter.getPath();
    if (path == null || path.isEmpty()) return true;
    return filterType == FILTER_PREFIX ? item.getPath().startsWith(path) : item.getPath().equals(path);
  }

  /** The ids of a request's assets, whose bytes the client library passes in descriptors. */
  private Map<String, String> readAssets(Bundle bundle) throws IOException {
    Map<String, String> ids = new LinkedHashMap<>();
    if (bundle == null) return ids;
    for (String key : bundle.keySet()) {
      Parcelable asset = bundle.getParcelable(key);
      if (asset == null) continue;
      // The app's Asset class, perhaps renamed by R8: read what it writes.
      Parcel p = Parcel.obtain();
      try {
        asset.writeToParcel(p, 0);
        p.setDataPosition(0);
        SafeParcels.Fields f = SafeParcels.read(p);
        byte[] bytes = f.bytes(2);
        ParcelFileDescriptor fd = f.parcelable(4, ParcelFileDescriptor.CREATOR);
        if (fd != null) {
          try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(fd)) {
            bytes = in.readAllBytes();
          }
        }
        String id = bytes != null ? id(bytes) : f.string(3);  // 3: a reference to an asset already stored
        if (bytes != null) assetBytes.put(id, bytes);
        if (id != null) ids.put(key, id);
      } finally {
        p.recycle();
      }
    }
    return ids;
  }

  /** Play services' asset id: the SHA-1 in URL-safe base64. */
  private static String id(byte[] bytes) {
    try {
      return Base64.getUrlEncoder().withoutPadding().encodeToString(MessageDigest.getInstance("SHA-1").digest(bytes));
    } catch (NoSuchAlgorithmException e) {
      throw new IllegalStateException(e);
    }
  }

  // The peers: PUT target source path data key:id:bytes,...   DEL target source uri   OWN target source path,...

  /** A peer connected: sends it this node's items, and the list of them. */
  void peerConnected(String peer) {
    synchronized (items) {
      List<String> paths = new ArrayList<>();
      for (Item item : items.values()) {
        if (!pilot.nodeId().equals(item.uri.getAuthority())) continue;
        paths.add(text(item.uri.getPath()));
        pilot.sendToNode(peer, "PUT " + peer + putLine(item));
      }
      pilot.sendToNode(peer, "OWN " + peer + " " + pilot.nodeId() + " " + (paths.isEmpty() ? "-" : String.join(",", paths)));
    }
  }

  private String putLine(Item item) {
    List<String> assets = new ArrayList<>();
    item.assets.forEach((key, id) -> {
      byte[] bytes = assetBytes.get(id);
      assets.add(text(key) + ":" + id + ":" + (bytes == null ? "-" : base64(bytes)));
    });
    return " " + pilot.nodeId() + " " + text(item.uri.getPath()) + " " + (item.data == null ? "-" : "=" + base64(item.data))
        + " " + (assets.isEmpty() ? "-" : String.join(",", assets));
  }

  /** A peer's line for this node; {@code words} is the line split at its spaces. Throws on one it cannot read. */
  void received(String[] words) {
    String source = words[2];
    switch (words[0]) {
      case "PUT" -> {
        byte[] data = words[4].equals("-") ? null : Base64.getDecoder().decode(words[4].substring(1));
        Map<String, String> assets = new LinkedHashMap<>();
        if (!words[5].equals("-")) {
          for (String asset : words[5].split(",")) {
            String[] parts = asset.split(":", 3);
            if (!parts[2].equals("-")) assetBytes.put(parts[1], Base64.getDecoder().decode(parts[2]));
            assets.put(untext(parts[0]), parts[1]);
          }
        }
        Item item = new Item(WearablePilot.uri(source, untext(words[3])), data, assets);
        synchronized (items) {
          Item before = items.put(item.uri.toString(), item);
          if (before == null || !before.sameContents(item)) changed(item, TYPE_CHANGED);
        }
      }
      case "DEL" -> {
        synchronized (items) {
          Item item = items.remove(untext(words[3]));
          if (item != null) changed(item, TYPE_DELETED);
        }
      }
      case "OWN" -> {
        Set<String> owned = new HashSet<>();
        if (!words[3].equals("-")) for (String path : words[3].split(",")) owned.add(untext(path));
        synchronized (items) {
          for (Item item : new ArrayList<>(items.values())) {
            if (!source.equals(item.uri.getAuthority()) || owned.contains(item.uri.getPath())) continue;
            items.remove(item.uri.toString());
            changed(item, TYPE_DELETED);
          }
        }
      }
      default -> throw new IllegalArgumentException(words[0]);
    }
  }

  private void changed(Item item, int type) {
    pilot.deliver(ACTION_DATA_CHANGED, item.uri, LISTENER_ON_DATA_CHANGED, p -> {
      p.writeInt(1);
      writeHolder(p, List.of(item), type, 0);
    });
  }

  private static String text(String s) {
    return base64(s.getBytes(StandardCharsets.UTF_8));
  }

  private static String untext(String s) {
    return new String(Base64.getDecoder().decode(s), StandardCharsets.UTF_8);
  }

  private static String base64(byte[] bytes) {
    return Base64.getEncoder().encodeToString(bytes);
  }

  // The client library's objects

  /** DataItemParcelable. */
  private void writeItem(Parcel p, Item item) {
    int hdr = beginSafeParcel(p);
    writeParcelableField(p, 2, out -> item.uri.writeToParcel(out, 0));
    Bundle assets = new Bundle();
    item.assets.forEach((key, id) -> assets.putParcelable(key, assetReference(key, id)));
    int pos = beginField(p, 4);
    p.writeBundle(assets);
    finishField(p, pos);
    writeByteArrayField(p, 5, item.data);
    finishSafeParcel(p, hdr);
  }

  /**
   * A DataItemAssetParcelable of the app's own class: a Bundle carries its class name, which the library keeps through
   * R8 for this reason (ReflectedParcelable).
   */
  private Parcelable assetReference(String key, String id) {
    Parcel p = Parcel.obtain();
    try {
      int hdr = beginSafeParcel(p);
      writeStringField(p, 2, id);
      writeStringField(p, 3, key);
      finishSafeParcel(p, hdr);
      p.setDataPosition(0);
      Class<?> cls = Class.forName("com.google.android.gms.wearable.internal.DataItemAssetParcelable", true, appClasses);
      return (Parcelable) ((Parcelable.Creator<?>) cls.getField("CREATOR").get(null)).createFromParcel(p);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("play-services-wearable without DataItemAssetParcelable", e);
    } finally {
      p.recycle();
    }
  }

  /** A DataHolder with a row for each asset of each item, or one row for an item with none. */
  private static void writeHolder(Parcel p, List<Item> items, int type, int status) {
    List<CursorWindow> windows = new ArrayList<>();
    try {
      int row = 0;
      for (Item item : items) {
        // A deleted item's event has its URI only.
        Map<String, String> assets = new HashMap<>(type == TYPE_DELETED ? Map.of() : item.assets);
        if (assets.isEmpty()) assets.put(null, null);
        boolean first = true;
        for (Map.Entry<String, String> asset : assets.entrySet()) {
          byte[] data = type == TYPE_DELETED || !first ? null : item.data;
          first = false;
          Object[] values = {item.uri.toString(), data, type, asset.getKey(), asset.getValue()};
          if (windows.isEmpty() || !addRow(windows.get(windows.size() - 1), row, values)) {
            CursorWindow window = new CursorWindow("wearable", WINDOW_BYTES);
            window.setStartPosition(row);
            window.setNumColumns(COLUMNS.length);
            windows.add(window);
            if (!addRow(window, row, values)) throw new IllegalStateException("item too large for a row: " + item.uri);
          }
          row++;
        }
      }
      int hdr = beginSafeParcel(p);
      int pos = beginField(p, 1);
      p.writeStringArray(COLUMNS);
      finishField(p, pos);
      SafeParcels.writeListField(p, 2, windows, (out, window) -> window.writeToParcel(out, 0));
      writeIntField(p, 3, status);
      writeIntField(p, 1000, 1);
      finishSafeParcel(p, hdr);
    } finally {
      for (CursorWindow window : windows) window.close();
    }
  }

  private static boolean addRow(CursorWindow window, int row, Object[] values) {
    if (!window.allocRow()) return false;
    for (int column = 0; column < values.length; column++) {
      Object v = values[column];
      boolean ok = v == null ? window.putNull(row, column)
          : v instanceof byte[] bytes ? window.putBlob(bytes, row, column)
          : v instanceof Integer n ? window.putLong(n, row, column)
          : window.putString((String) v, row, column);
      if (!ok) {
        window.freeLastRow();
        return false;
      }
    }
    return true;
  }
}
