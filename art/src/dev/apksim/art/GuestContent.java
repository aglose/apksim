package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.concurrent.CopyOnWriteArrayList;

/** Per-VM content notifications. No queries or subscriptions are sent to the host. */
final class GuestContent {
  static final String RESOLVER = "Landroid/content/ContentResolver;";
  static final String OBSERVER = "Landroid/database/ContentObserver;";
  static final String MEDIA = "Landroid/provider/MediaStore$";
  private static final String CHANGE = "(Z" + Extras.URI_TYPE + ")V", FLAGS = "(Z" + Extras.URI_TYPE + "I)V", ALL = "(ZLjava/util/Collection;I)V";

  private final Map<String, Obj> constants = new HashMap<>();
  record Registration(GuestUri address, boolean descendants, Obj observer) {
    private static String normalize(String authority, String p) {
      if ("media".equals(authority) && p != null && p.startsWith("/external_primary/"))
        return "/external/" + p.substring("/external_primary/".length());
      return p;
    }
    boolean matches(GuestUri uri) {
      if (!Objects.equals(uri.authority(), address.authority())) return false;
      String target = normalize(uri.authority(), uri.encodedPath());
      String path = normalize(address.authority(), address.encodedPath());
      return path.equals(target) || path.startsWith(target + "/") || descendants && target.startsWith(path + "/");
    }
  }
  private final CopyOnWriteArrayList<Registration> observers = new CopyOnWriteArrayList<>();

  synchronized Obj uri(String owner, String field) {
    String volume = switch (field) {
      case "EXTERNAL_CONTENT_URI" -> "external";
      case "INTERNAL_CONTENT_URI" -> "internal";
      default -> throw new UnsupportedOperationException(owner + "." + field);
    };
    return constants.computeIfAbsent(owner + field, k -> collection(owner, volume));
  }

  private static Obj collection(String owner, String volume) {
    String path = switch (owner) {
      case MEDIA + "Images$Media;" -> "images/media";
      case MEDIA + "Video$Media;" -> "video/media";
      case MEDIA + "Audio$Media;" -> "audio/media";
      case MEDIA + "Files;" -> "file";
      case MEDIA + "Downloads;" -> "downloads";
      // Nothing scans tags or makes these: they are empty (GuestMedia.UNFILLED), as on the default engine.
      case MEDIA + "Audio$Albums;" -> "audio/albums";
      case MEDIA + "Audio$Artists;" -> "audio/artists";
      case MEDIA + "Audio$Genres;" -> "audio/genres";
      case MEDIA + "Audio$Playlists;" -> "audio/playlists";
      case MEDIA + "Images$Thumbnails;" -> "images/thumbnails";
      case MEDIA + "Video$Thumbnails;" -> "video/thumbnails";
      default -> throw new UnsupportedOperationException(owner + " collection");
    };
    if (!volume.matches("[a-z0-9_-]+")) throw new Vm.Thrown(new IllegalArgumentException("volume"));
    return GuestUri.parse("content://media/" + volume + "/" + path);
  }

  /** On the observer's handler, if it has one. The widest onChange calls the next, down to onChange(boolean). */
  private static void dispatch(Vm vm, Obj observer, int self, Object uris, int flags) {
    if (observer.data instanceof Obj handler) {
      Obj task = vm.allocate("Ljava/lang/Runnable;");
      task.data = new Dynamic.Target() {
        public boolean matches(String key) { return key.equals("run()V"); }
        public Object call(Vm vm, String key, Object[] words) { return vm.call(observer, "onChange", ALL, self, uris, flags); }
      };
      vm.framework.loopers.post(handler, task, 0);
    } else vm.call(observer, "onChange", ALL, self, uris, flags);
  }
  private static List<Object> only(Object uri) { return new ArrayList<>(Collections.singletonList(uri)); }

  Object invoke(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (owner.equals(OBSERVER)) {
      switch (method) {
        case "<init>(Landroid/os/Handler;)V" -> self.data = a[0];
        case "dispatchChange(Z)V" -> dispatch(vm, self, (int) a[0], only(null), 0);
        case "dispatchChange" + CHANGE -> dispatch(vm, self, (int) a[0], only(a[1]), 0);
        case "dispatchChange" + FLAGS -> dispatch(vm, self, (int) a[0], only(a[1]), (int) a[2]);
        case "dispatchChange" + ALL -> dispatch(vm, self, (int) a[0], a[1], (int) a[2]);
        case "onChange" + ALL -> { for (Object uri : (Iterable<?>) vm.bridge.toHost(a[1], Iterable.class)) vm.call(self, "onChange", FLAGS, a[0], uri, a[2]); }
        case "onChange" + CHANGE -> vm.call(self, "onChange", "(Z)V", a[0]);
        case "onChange(Z" + Extras.URI_TYPE + "I)V" -> vm.call(self, "onChange", CHANGE, a[0], a[1]);
        case "onChange(Z)V" -> { return null; }
        case "deliverSelfNotifications()Z" -> { return 0; }
        default -> throw new UnsupportedOperationException(owner + "." + method);
      }
    } else if (owner.equals(RESOLVER)) {
      switch (method) {
        case "registerContentObserver(" + Extras.URI_TYPE + "Z" + OBSERVER + ")V" ->
            observers.add(new Registration((GuestUri) ((Obj) a[0]).data, (int) a[1] != 0, (Obj) Objects.requireNonNull(a[2])));
        case "unregisterContentObserver(" + OBSERVER + ")V" -> observers.removeIf(r -> r.observer == a[0]);
        case "notifyChange(" + Extras.URI_TYPE + OBSERVER + ")V", "notifyChange(" + Extras.URI_TYPE + OBSERVER + "Z)V",
             "notifyChange(" + Extras.URI_TYPE + OBSERVER + "I)V" -> {
          Obj uri = (Obj) a[0];
          int flags = a.length > 2 && method.endsWith("I)V") ? (int) a[2] : 0;
          notifyLocal(vm, uri, a[1], flags);
          if (vm.processes != null) vm.processes.tellObservers(uri, flags);
        }
        default -> throw new UnsupportedOperationException(owner + "." + method);
      }
    } else if (method.equals("getContentUri(Ljava/lang/String;)" + Extras.URI_TYPE)) {
      return collection(owner, (String) a[0]);
    } else if (method.equals("getContentUri(Ljava/lang/String;J)" + Extras.URI_TYPE)) {
      return GuestUri.parse(GuestUri.of(collection(owner, (String) a[0])).text() + "/" + (long) a[1]);
    } else if (owner.equals(MEDIA + "Images$Media;") && method.equals("getBitmap(" + RESOLVER + Extras.URI_TYPE + ")Landroid/graphics/Bitmap;")) {
      Object in = vm.call(a[0], "openInputStream", "(" + Extras.URI_TYPE + ")Ljava/io/InputStream;", a[1]);
      try {
        return vm.callStatic("Landroid/graphics/BitmapFactory;", "decodeStream", "(Ljava/io/InputStream;)Landroid/graphics/Bitmap;", in);
      } finally {
        if (in != null) vm.call(in, "close", "()V");
      }
    } else if (owner.equals(MEDIA + "Images$Media;") && method.equals("insertImage(" + RESOLVER + "Landroid/graphics/Bitmap;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;")) {
      Obj imagesUri = collection(MEDIA + "Images$Media;", "external_primary");
      String title = a[2] != null && !a[2].toString().isEmpty() ? a[2].toString() : "IMG_" + System.currentTimeMillis();
      Obj values = GuestValues.make(vm, Map.of("_display_name", title + ".jpg", "title", title, "mime_type", "image/jpeg"));
      Obj inserted = (Obj) vm.call(a[0], "insert", "(" + Extras.URI_TYPE + "Landroid/content/ContentValues;)" + Extras.URI_TYPE, imagesUri, values);
      if (inserted == null) return null;
      Object out = vm.call(a[0], "openOutputStream", "(" + Extras.URI_TYPE + ")Ljava/io/OutputStream;", inserted);
      try {
        Object jpeg = vm.callStatic("Landroid/graphics/Bitmap$CompressFormat;", "valueOf", "(Ljava/lang/String;)Landroid/graphics/Bitmap$CompressFormat;", "JPEG");
        vm.call(a[1], "compress", "(Landroid/graphics/Bitmap$CompressFormat;ILjava/io/OutputStream;)Z", jpeg, 90, out);
      } finally {
        if (out != null) vm.call(out, "close", "()V");
      }
      return GuestUri.of(inserted).text();
    } else throw new UnsupportedOperationException(owner + "." + method);
    return null;
  }

  void notifyFromRemote(Vm vm, Obj uri, int flags) {
    notifyLocal(vm, uri, null, flags);
  }

  private void notifyLocal(Vm vm, Obj uri, Object origin, int flags) {
    Jobs.of(vm).changed(uri);
    for (Registration r : observers) {
      if (!r.matches((GuestUri) uri.data)) continue;
      boolean same = r.observer == origin;
      if (!same || (int) vm.call(r.observer, "deliverSelfNotifications", "()Z") != 0)
        dispatch(vm, r.observer, same ? 1 : 0, only(uri), flags);
    }
  }
}
