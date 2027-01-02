package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** MediaSession with the controllers of the same app. No other app or system player listens on this device. */
final class MediaSessions {
  private static final String P = "Landroid/media/session/";
  static final String SESSION = P + "MediaSession;", CALLBACK = P + "MediaSession$Callback;", TOKEN = P + "MediaSession$Token;";
  static final String CONTROLLER = P + "MediaController;", CONTROLS = P + "MediaController$TransportControls;", WATCHER = P + "MediaController$Callback;";
  static final String METADATA = "Landroid/media/MediaMetadata;", METADATA_BUILDER = "Landroid/media/MediaMetadata$Builder;", MANAGER = P + "MediaSessionManager;";
  static final String PLAYBACK = P + "MediaController$PlaybackInfo;", STATES = P + "PlaybackState$Builder;";
  private static final String STATE = P + "PlaybackState;", BUNDLE = Extras.BUNDLE, S = "Ljava/lang/String;", TEXT = "Ljava/lang/CharSequence;", INTENT = Intents.TYPE;
  private static final String HANDLER = "Landroid/os/Handler;", LIST = "Ljava/util/List;", KEY = "Landroid/view/KeyEvent;";

  private static final class Session {
    final String tag;
    Object callback, handler;
    Obj token, controller;
    boolean active, released;
    Thread telling; // the thread that runs a callback now
    final Map<String, Object> values = new LinkedHashMap<>();
    final List<Object[]> watchers = new ArrayList<>();
    Session(String tag) { this.tag = tag; }
  }

  private MediaSessions() {}

  static String tokenTag(Obj token) {
    return token.data instanceof Session s ? s.tag : "";
  }

  static Obj remoteToken(Vm vm, String tag) {
    return token(vm, new Session(tag == null ? "" : tag));
  }

  private static Obj token(Vm vm, Session s) {
    if (s.token == null) { s.token = vm.allocate(TOKEN); s.token.data = s; }
    return s.token;
  }

  private static Obj view(Vm vm, String type, Session s) {
    Obj out = vm.allocate(type);
    out.data = s;
    return out;
  }

  /** Store a value and tell the controllers. */
  private static Object put(Vm vm, Session s, String name, Object value, String changed, String type) {
    s.values.put(name, value);
    if (changed != null) for (Object[] w : List.copyOf(s.watchers)) Tasks.post(vm, w[1], () -> vm.call(w[0], changed, "(" + type + ")V", value));
    return null;
  }

  private static void tell(Vm vm, Session s, String name, String desc, Object... args) {
    Object callback = s.callback;
    if (callback != null) Tasks.post(vm, s.handler, () -> {
      if (s.callback != callback) return;
      s.telling = Thread.currentThread();
      try { vm.call(callback, name, desc, args); } finally { s.telling = null; }
    });
  }

  private static Object session(Vm vm, String method, Obj self, Object[] a) {
    if (method.startsWith("<init>(Landroid/content/Context;" + S)) {
      if (a[1] == null || ((String) a[1]).isEmpty()) throw new Vm.Thrown(new IllegalArgumentException("tag cannot be null or empty"));
      Session s = new Session((String) a[1]);
      if (a.length > 2) s.values.put("info", a[2]);
      self.data = s;
      return null;
    }
    Session s = (Session) self.data;
    switch (method) {
      case "setCallback(" + CALLBACK + ")V", "setCallback(" + CALLBACK + HANDLER + ")V" -> {
        s.callback = a[0];
        s.handler = a.length > 1 ? a[1] : null;
        return null;
      }
      case "setActive(Z)V" -> { s.active = (int) a[0] != 0; return null; }
      case "isActive()Z" -> { return s.active ? 1 : 0; }
      case "release()V" -> {
        if (s.released) return null;
        s.released = true;
        s.active = false;
        s.callback = null;
        for (Object[] w : List.copyOf(s.watchers)) Tasks.post(vm, w[1], () -> vm.call(w[0], "onSessionDestroyed", "()V"));
        return null;
      }
      case "getSessionToken()" + TOKEN -> { return token(vm, s); }
      case "getController()" + CONTROLLER -> { return s.controller != null ? s.controller : (s.controller = view(vm, CONTROLLER, s)); }
      case "setPlaybackState(" + STATE + ")V" -> { return put(vm, s, "state", a[0], "onPlaybackStateChanged", STATE); }
      case "setMetadata(" + METADATA + ")V" -> { return put(vm, s, "metadata", a[0], "onMetadataChanged", METADATA); }
      case "setQueue(" + LIST + ")V" -> { return put(vm, s, "queue", a[0], "onQueueChanged", LIST); }
      case "setQueueTitle(" + TEXT + ")V" -> { return put(vm, s, "queueTitle", a[0], "onQueueTitleChanged", TEXT); }
      case "setExtras(" + BUNDLE + ")V" -> { return put(vm, s, "extras", a[0], "onExtrasChanged", BUNDLE); }
      case "setFlags(I)V" -> { return put(vm, s, "flags", a[0], null, null); }
      case "setRatingType(I)V" -> { return put(vm, s, "rating", a[0], null, null); }
      case "setSessionActivity(Landroid/app/PendingIntent;)V" -> { return put(vm, s, "activity", a[0], null, null); }
      case "setPlaybackToLocal(Landroid/media/AudioAttributes;)V" -> { s.values.remove("remote"); return put(vm, s, "attributes", a[0], null, null); }
      case "setPlaybackToRemote(Landroid/media/VolumeProvider;)V" -> { return put(vm, s, "remote", a[0], null, null); }
      case "getCurrentControllerInfo()Landroid/media/session/MediaSessionManager$RemoteUserInfo;" -> {
        if (s.telling != Thread.currentThread()) throw new Vm.Thrown(new IllegalStateException("This should be called inside of MediaSession.Callback methods"));
        return Beans.make(vm, "Landroid/media/session/MediaSessionManager$RemoteUserInfo;", "packageName", vm.framework.context.pkg, "pid", Processes.pid(), "uid", Processes.UID);
      }
      // Who gets a media button once the app is gone. The simulator has none to press then.
      case "setMediaButtonReceiver(Landroid/app/PendingIntent;)V", "setMediaButtonBroadcastReceiver(Landroid/content/ComponentName;)V" -> { return null; }
      case "sendSessionEvent(" + S + BUNDLE + ")V" -> {
        for (Object[] w : List.copyOf(s.watchers)) Tasks.post(vm, w[1], () -> vm.call(w[0], "onSessionEvent", "(" + S + BUNDLE + ")V", a[0], a[1]));
        return null;
      }
    }
    return Platform.MISSING;
  }

  private static Object controller(Vm vm, String method, Obj self, Object[] a) {
    if (method.equals("<init>(Landroid/content/Context;" + TOKEN + ")V")) { self.data = ((Obj) a[1]).data; return null; }
    Session s = (Session) self.data;
    switch (method) {
      case "getPlaybackState()" + STATE -> { return s.values.get("state"); }
      case "getMetadata()" + METADATA -> { return s.values.get("metadata"); }
      case "getQueue()" + LIST -> { return s.values.get("queue"); }
      case "getQueueTitle()" + TEXT -> { return s.values.get("queueTitle"); }
      case "getExtras()" + BUNDLE -> { return s.values.get("extras"); }
      case "getSessionInfo()" + BUNDLE -> { return s.values.get("info") != null ? s.values.get("info") : vm.construct(BUNDLE); }
      case "getFlags()J" -> { return ((Number) s.values.getOrDefault("flags", 0)).longValue(); }
      case "getRatingType()I" -> { return s.values.getOrDefault("rating", 0); }
      case "getSessionActivity()Landroid/app/PendingIntent;" -> { return s.values.get("activity"); }
      case "getPackageName()" + S -> { return vm.framework.context.pkg; }
      case "getTag()" + S -> { return s.tag; }
      case "getSessionToken()" + TOKEN -> { return token(vm, s); }
      case "getTransportControls()" + CONTROLS -> { return view(vm, CONTROLS, s); }
      case "getPlaybackInfo()" + PLAYBACK -> { return view(vm, PLAYBACK, s); }
      case "registerCallback(" + WATCHER + ")V", "registerCallback(" + WATCHER + HANDLER + ")V" -> {
        s.watchers.add(new Object[]{a[0], a.length > 1 ? a[1] : null});
        return null;
      }
      case "unregisterCallback(" + WATCHER + ")V" -> { s.watchers.removeIf(w -> w[0] == a[0]); return null; }
      case "sendCommand(" + S + BUNDLE + "Landroid/os/ResultReceiver;)V" -> {
        tell(vm, s, "onCommand", "(" + S + BUNDLE + "Landroid/os/ResultReceiver;)V", a);
        return null;
      }
      case "dispatchMediaButtonEvent(" + KEY + ")Z" -> {
        Obj intent = vm.construct(INTENT, "(" + S + ")V", "android.intent.action.MEDIA_BUTTON");
        vm.call(intent, "putExtra", "(" + S + "Landroid/os/Parcelable;)" + INTENT, "android.intent.extra.KEY_EVENT", a[0]);
        tell(vm, s, "onMediaButtonEvent", "(" + INTENT + ")Z", intent);
        return s.callback == null ? 0 : 1;
      }
    }
    return Platform.MISSING;
  }

  /** Each transport control is the callback of the same name: play() is onPlay(). */
  private static Object controls(Vm vm, String method, Obj self, Object[] a) {
    int open = method.indexOf('(');
    String name = method.substring(0, open), desc = method.substring(open);
    switch (name) {
      case "prepare", "prepareFromMediaId", "prepareFromSearch", "prepareFromUri", "play", "playFromMediaId", "playFromSearch", "playFromUri", "skipToQueueItem",
          "pause", "stop", "seekTo", "fastForward", "skipToNext", "rewind", "skipToPrevious", "setRating", "setPlaybackSpeed" ->
          tell(vm, (Session) self.data, "on" + Character.toUpperCase(name.charAt(0)) + name.substring(1), desc, a);
      case "sendCustomAction" -> {
        Object action = a[0] instanceof Obj custom ? Beans.value(custom, "action", S) : a[0];
        tell(vm, (Session) self.data, "onCustomAction", "(" + S + BUNDLE + ")V", action, a[1]);
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static Object callback(Vm vm, String method, Obj self, Object[] a) {
    if (!method.equals("onMediaButtonEvent(" + INTENT + ")Z")) return method.endsWith(")V") ? null : Platform.MISSING; // <init> and every onX
    Object key = vm.call(a[0], "getParcelableExtra", "(" + S + ")Landroid/os/Parcelable;", "android.intent.extra.KEY_EVENT");
    if (!(key instanceof Obj) || (int) vm.call(key, "getAction", "()I") != 0) return 0;
    String call = switch ((int) vm.call(key, "getKeyCode", "()I")) {
      case 126 -> "onPlay"; case 127 -> "onPause"; case 86 -> "onStop"; case 87 -> "onSkipToNext"; case 88 -> "onSkipToPrevious";
      case 90 -> "onFastForward"; case 89 -> "onRewind"; case 79, 85 -> "toggle"; default -> null;
    };
    if (call == null) return 0;
    Obj state = null;
    for (Object found : MediaSessions.all(vm)) if (((Session) found).callback == self) state = (Obj) ((Session) found).values.get("state");
    if (call.equals("toggle")) call = state != null && (int) Beans.value(state, "state", "I") == 3 ? "onPause" : "onPlay";
    vm.call(self, call, "()V");
    return 1;
  }

  private static final class Known { final List<Object> sessions = new ArrayList<>(); Known(Vm vm) {} }
  private static List<Object> all(Vm vm) { return vm.state(Known.class, Known::new).sessions; }

  private static Object metadata(Vm vm, String owner, String method, Obj self, Object[] a) {
    int open = method.indexOf('(');
    String name = method.substring(0, open);
    if (name.equals("<init>")) {
      self.data = a.length == 0 ? new LinkedHashMap<String, Object>() : new LinkedHashMap<>(map(a[0]));
      return null;
    }
    Map<String, Object> values = map(self);
    if (owner.equals(METADATA_BUILDER)) {
      switch (name) {
        case "putText", "putString", "putLong", "putRating", "putBitmap" -> { values.put((String) a[0], a[1]); return self; }
        case "setBitmapDimensionLimit" -> { return self; } // a bitmap is not copied between processes here, which is what the limit is for
        case "build" -> {
          Obj out = vm.allocate(METADATA);
          out.data = new LinkedHashMap<>(values);
          return out;
        }
      }
      return Platform.MISSING;
    }
    switch (name) {
      case "containsKey" -> { return values.containsKey(a[0]) ? 1 : 0; }
      case "getText", "getBitmap", "getRating" -> { return values.get(a[0]); }
      case "getString" -> { Object text = values.get(a[0]); return text == null ? null : text instanceof String ? text : vm.call(text, "toString", "()" + S); }
      case "getLong" -> { return values.getOrDefault(a[0], 0L); }
      case "size" -> { return values.size(); }
      case "keySet" -> { return new java.util.HashSet<>(values.keySet()); }
      case "describeContents" -> { return 0; }
      case "getDescription" -> {
        String k = "android.media.metadata.";
        Object title = values.get(k + "DISPLAY_TITLE") != null ? values.get(k + "DISPLAY_TITLE") : values.get(k + "TITLE");
        Object art = values.get(k + "DISPLAY_ICON") != null ? values.get(k + "DISPLAY_ICON") : values.get(k + "ART") != null ? values.get(k + "ART") : values.get(k + "ALBUM_ART");
        return Beans.make(vm, "Landroid/media/MediaDescription;", "mediaId", values.get(k + "MEDIA_ID"), "title", title, "subtitle",
            values.get(k + "DISPLAY_SUBTITLE") != null ? values.get(k + "DISPLAY_SUBTITLE") : values.get(k + "ARTIST"),
            "description", values.get(k + "DISPLAY_DESCRIPTION") != null ? values.get(k + "DISPLAY_DESCRIPTION") : values.get(k + "ALBUM"), "iconBitmap", art);
      }
    }
    return Platform.MISSING;
  }
  @SuppressWarnings("unchecked")
  private static Map<String, Object> map(Object o) { return (Map<String, Object>) ((Obj) o).data; }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    if (self == null) return Platform.MISSING;
    return switch (owner) {
      case SESSION -> {
        Object answer = session(vm, method, self, a);
        if (method.startsWith("<init>")) all(vm).add(self.data);
        if (method.equals("release()V")) all(vm).remove(self.data);
        yield answer;
      }
      case CALLBACK -> callback(vm, method, self, a);
      case WATCHER -> method.endsWith(")V") ? null : Platform.MISSING;
      case CONTROLLER -> controller(vm, method, self, a);
      case CONTROLS -> controls(vm, method, self, a);
      case TOKEN -> switch (method) {
        case "describeContents()I" -> 0;
        case "hashCode()I" -> System.identityHashCode(self.data);
        case "equals(Ljava/lang/Object;)Z" -> a[0] instanceof Obj o && o.data == self.data ? 1 : 0;
        default -> Platform.MISSING;
      };
      case PLAYBACK -> {
        Session s = (Session) self.data;
        yield switch (method) {
          case "getPlaybackType()I" -> s.values.get("remote") == null ? 1 : 2;
          case "getAudioAttributes()Landroid/media/AudioAttributes;" -> s.values.get("attributes") != null ? s.values.get("attributes")
              : vm.allocate("Landroid/media/AudioAttributes;");
          case "getCurrentVolume()I", "getMaxVolume()I" -> s.values.get("remote") != null ? vm.call(s.values.get("remote"), method.substring(0, method.indexOf('(')), "()I")
              : vm.call(vm.framework.context.instance("Landroid/media/AudioManager;"), method.contains("Max") ? "getStreamMaxVolume" : "getStreamVolume", "(I)I", 3);
          case "getVolumeControl()I" -> s.values.get("remote") != null ? vm.call(s.values.get("remote"), "getVolumeControl", "()I") : 2;
          default -> Platform.MISSING;
        };
      }
      case STATES -> { // the setters with several values: Beans has the others
        switch (method.substring(0, method.indexOf(')') + 1)) {
          case "setState(IJFJ)", "setState(IJF)" -> {
            Beans.set(self, "state", a[0]);
            Beans.set(self, "position", a[1]);
            Beans.set(self, "playbackSpeed", a[2]);
            Beans.set(self, "lastPositionUpdateTime", a.length > 3 ? a[3] : vm.framework.now());
            yield self;
          }
          case "addCustomAction(" + S + TEXT + "I)" -> {
            yield vm.call(self, "addCustomAction", "(" + P + "PlaybackState$CustomAction;)" + STATES,
                Beans.make(vm, P + "PlaybackState$CustomAction;", "action", a[0], "name", a[1], "icon", a[2]));
          }
          default -> { yield Platform.MISSING; }
        }
      }
      case MANAGER -> switch (method.substring(0, method.indexOf('('))) {
        // Other apps' sessions need the notification listener or system permission, and there are none.
        case "getActiveSessions" -> throw new Vm.Thrown(new SecurityException("Missing permission to control media."));
        case "isTrustedForMediaControl" -> 0;
        default -> Platform.MISSING;
      };
      default -> metadata(vm, owner, method, self, a);
    };
  }
}
