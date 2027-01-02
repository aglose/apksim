package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** android.app.PendingIntent and its IntentSender. A token stands for an operation the app itself could start. */
final class PendingIntents {
  static final String TYPE = "Landroid/app/PendingIntent;", SENDER = "Landroid/content/IntentSender;";
  private static final String CONTEXT = "Landroid/content/Context;", INTENT = Intents.TYPE, B = "Landroid/os/Bundle;";
  private static final String FINISHED = "Landroid/app/PendingIntent$OnFinished;", HANDLER = "Landroid/os/Handler;", S = "Ljava/lang/String;";
  private static final int ONE_SHOT = 0x40000000, NO_CREATE = 0x20000000, CANCEL = 0x10000000, UPDATE = 0x08000000;
  private static final int IMMUTABLE = 0x04000000, MUTABLE = 0x02000000;

  record Key(String kind, int code, int flags, List<Intents.Filter> filters) {}
  static final class Token {
    final Key key;
    Obj[] intents;
    Object options;
    boolean canceled;
    Screen screen; // of createPendingResult
    Token(Key key, Obj[] intents, Object options) { this.key = key; this.intents = intents; this.options = options; }
  }

  private final Vm vm;
  private final Map<Key, Obj> tokens = new HashMap<>();
  private PendingIntents(Vm vm) { this.vm = vm; }

  static PendingIntents of(Vm vm) { return vm.state(PendingIntents.class, PendingIntents::new); }

  private static Obj[] copies(Obj[] intents) { return Arrays.stream(intents).map(Intents::copy).toArray(Obj[]::new); }

  private synchronized Obj token(String kind, int code, Obj[] intents, int flags, Object options) {
    int mutability = flags & (MUTABLE | IMMUTABLE);
    if (mutability == (MUTABLE | IMMUTABLE))
      throw new Vm.Thrown(new IllegalArgumentException("Cannot set both FLAG_IMMUTABLE and FLAG_MUTABLE for PendingIntent"));
    var manifest = vm.framework.manifest;
    if (mutability == 0 && manifest != null && manifest.targetSdk() >= 31)
      throw new Vm.Thrown(new IllegalArgumentException(vm.framework.context.pkg + ": Targeting S+ (version 31 and above) requires that one of "
          + "FLAG_IMMUTABLE or FLAG_MUTABLE be specified when creating a PendingIntent."));
    Key key = new Key(kind, code, flags & (ONE_SHOT | IMMUTABLE | MUTABLE), Arrays.stream(intents).map(i -> Intents.of(i).filter()).toList());
    Obj current = tokens.get(key);
    if (current != null) {
      if ((flags & CANCEL) == 0) {
        if ((flags & UPDATE) != 0) ((Token) current.data).intents = copies(intents);
        return current;
      }
      cancel(current);
    }
    if ((flags & NO_CREATE) != 0) return null;
    if (tokens.size() >= 4096) throw new Vm.Thrown(new IllegalStateException("guest PendingIntent limit"));
    Obj obj = new Obj(TYPE);
    obj.data = new Token(key, copies(intents), options);
    tokens.put(key, obj);
    return obj;
  }

  /** Activity.createPendingResult: whoever sends it answers the activity as if it had started them. */
  Obj result(Screen screen, int request, Obj intent, int flags) {
    Obj made = token("result " + System.identityHashCode(screen), request, new Obj[]{intent}, flags, null);
    if (made != null) ((Token) made.data).screen = screen;
    return made;
  }

  synchronized void cancel(Obj pending) {
    Token token = (Token) pending.data;
    token.canceled = true;
    tokens.remove(token.key, pending);
    GuestAlarms.of(vm).cancel(pending);
  }

  static Token of(Object pending) { return (Token) ((Obj) pending).data; }

  /** Reconstructs a PendingIntent received from another process of the same app. */
  Obj fromRemote(String kind, int code, Obj[] intents, int flags) {
    int f = (flags & (IMMUTABLE | MUTABLE | ONE_SHOT)) | UPDATE;
    if ((f & (IMMUTABLE | MUTABLE)) == 0) f |= IMMUTABLE;
    return token(kind, code, intents, f, null);
  }

  /** startIntentSenderForResult of the activity CALLER, which asks for the one of PEER, or for the first of its several (getActivities) and hears of no result then. */
  void starts(Obj caller, Obj peer, Obj fill, int request) {
    Obj[] intents = taken(peer, fill, true);
    if (intents.length == 1) Launches.start(vm, caller, intents[0], request);
    else Launches.several(vm, caller, intents);
  }

  /** The intents to run as PEER is sent, null if it is canceled and that is no exception. */
  private Obj[] taken(Obj peer, Obj fill, boolean exception) {
    Token token = (Token) peer.data;
    Obj[] intents;
    synchronized (this) {
      if (token.canceled) {
        if (!exception) return null;
        throw peer.type.equals(SENDER) ? Platform.error(vm, "Landroid/content/IntentSender$SendIntentException;", null)
            : Platform.error(vm, "Landroid/app/PendingIntent$CanceledException;", null);
      }
      intents = copies(token.intents);
      if ((token.key.flags & ONE_SHOT) != 0) {
        token.canceled = true;
        tokens.remove(token.key);
      }
    }
    if (fill != null && (token.key.flags & IMMUTABLE) == 0) vm.call(intents[intents.length - 1], "fillIn", "(" + INTENT + "I)I", fill, 0);
    return intents;
  }

  /** Run what the token stands for. Null fill leaves the intent as it was made. */
  void send(Obj peer, int code, Obj fill, Object finished, Object handler, boolean exception) {
    Token token = (Token) peer.data;
    Obj[] intents = taken(peer, fill, exception);
    if (intents == null) return;
    Runnable deliver = () -> {
      if (token.screen != null) vm.framework.answer(token.screen, new Framework.Result(token.key.code, code, intents[0]));
      else switch (token.key.kind) {
        case "getActivity", "getActivities" -> Launches.background(vm, intents);
        case "getBroadcast" -> Broadcasts.of(vm).pendingIntent(intents[0], code);
        case "getService" -> Services.of(vm).start(intents[0], false);
        default -> Services.of(vm).start(intents[0], true);
      }
      if (finished != null) {
        String as = vm.isInstance(finished, FINISHED) ? TYPE : SENDER; // each has a listener of its own
        Tasks.post(vm, handler, () -> vm.call(finished, "onSendFinished", "(" + as + INTENT + "I" + S + B + ")V", peer(peer, as), intents[0], code, null, null));
      }
    };
    if (exception) vm.framework.loopers.postMain(deliver);
    else deliver.run(); // an alarm, already on its own turn of the main queue
  }

  /** PEER as a PendingIntent or an IntentSender, as AS says: two types for one token. */
  static Obj peer(Obj peer, String as) {
    if (peer.type.equals(as)) return peer;
    Obj out = new Obj(as);
    out.data = peer.data;
    return out;
  }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    int open = method.indexOf('(');
    String name = method.substring(0, open);
    PendingIntents all = of(vm);
    if (self == null) {
      return switch (name) {
        case "getActivity", "getBroadcast", "getService", "getForegroundService" ->
            all.token(name, (int) a[1], new Obj[]{(Obj) a[2]}, (int) a[3], a.length > 4 ? a[4] : null);
        case "getActivities" -> {
          Object[] intents = (Object[]) a[2];
          yield all.token(name, (int) a[1], Arrays.copyOf(intents, intents.length, Obj[].class), (int) a[3], a.length > 4 ? a[4] : null);
        }
        case "writePendingIntentOrNullToParcel" -> vm.call(a[1], "writeStrongBinder", "(Landroid/os/IBinder;)V", a[0]);
        case "writeIntentSenderOrNullToParcel" -> vm.call(a[1], "writeStrongBinder", "(Landroid/os/IBinder;)V", a[0]);
        case "readPendingIntentOrNullFromParcel", "readIntentSenderOrNullFromParcel" -> {
          if (a[0] instanceof Obj parcel && parcel.data instanceof Parcels p && p.consumeMissingPendingIntent()) yield null;
          yield vm.call(a[0], "readStrongBinder", "()Landroid/os/IBinder;");
        }
        default -> Platform.MISSING;
      };
    }
    if (!(self.data instanceof Token token)) return Platform.MISSING;
    switch (name) {
      case "send", "sendIntent" -> {
        int code = a.length == 0 ? 0 : a[0] instanceof Integer i ? i : a.length > 1 && a[1] instanceof Integer j ? j : 0;
        Obj fill = null;
        Object finished = null, handler = null;
        String[] types = method.substring(open + 1, method.indexOf(')')).split(";");
        int at = 0;
        // The variants differ only in which of these they take: find each by its type.
        for (String part : types) {
          if (part.isEmpty()) continue;
          int primitives = 0;
          while (primitives < part.length() && part.charAt(primitives) != 'L') { primitives++; at++; }
          if (primitives == part.length()) break;
          Object value = a[at++];
          String type = part.substring(primitives) + ";";
          if (type.equals(INTENT)) fill = (Obj) value;
          else if (type.endsWith("$OnFinished;")) finished = value;
          else if (type.equals(HANDLER)) handler = value;
        }
        all.send(self, code, fill, finished, handler, true);
        return null;
      }
      case "cancel" -> { all.cancel(self); return null; }
      case "getIntentSender" -> {
        Obj out = new Obj(SENDER);
        out.data = token;
        return out;
      }
      case "getCreatorPackage", "getTargetPackage" -> { return vm.framework.context.pkg; }
      case "getCreatorUid" -> { return 10000; }
      case "getCreatorUserHandle" -> { return vm.callStatic("Landroid/os/UserHandle;", "getUserHandleForUid", "(I)Landroid/os/UserHandle;", 10000); }
      case "isImmutable" -> { return (token.key.flags & IMMUTABLE) != 0 ? 1 : 0; }
      case "isActivity" -> { return token.key.kind.startsWith("getActivit") ? 1 : 0; }
      case "isBroadcast" -> { return token.key.kind.equals("getBroadcast") ? 1 : 0; }
      case "isService" -> { return token.key.kind.equals("getService") ? 1 : 0; }
      case "isForegroundService" -> { return token.key.kind.equals("getForegroundService") ? 1 : 0; }
      case "equals" -> { return a[0] instanceof Obj o && o.type.equals(self.type) && o.data == token ? 1 : 0; }
      case "hashCode" -> { return System.identityHashCode(token); }
      case "toString" -> { return (self.type.equals(TYPE) ? "PendingIntent{" : "IntentSender{") + Integer.toHexString(System.identityHashCode(token)) + "}"; }
      case "describeContents" -> { return 0; }
      default -> { return Platform.MISSING; }
    }
  }
}
