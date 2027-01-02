package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/** Binder, Messenger, ResultReceiver, RemoteCallbackList and ParcelUuid. Everything an app can reach is in its own
 * process, where Android calls onTransact directly on the caller's thread. */
final class Binders {
  static final String BINDER = "Landroid/os/Binder;", IBINDER = "Landroid/os/IBinder;", MESSENGER = "Landroid/os/Messenger;",
      RECEIVER = "Landroid/os/ResultReceiver;", CALLBACKS = "Landroid/os/RemoteCallbackList;", UUID = "Landroid/os/ParcelUuid;";
  private static final String FACE = "Landroid/os/IInterface;", PARCEL = Parcels.TYPE, S = "Ljava/lang/String;", OBJ = "Ljava/lang/Object;",
      DEATH = "Landroid/os/IBinder$DeathRecipient;", HANDLER = Loopers.HANDLER;
  private static final int INTERFACE = '_' << 24 | 'N' << 16 | 'T' << 8 | 'F';
  private static final int IMESSENGER_SEND = 1;

  record CallingIdentity(int uid, int pid) {}
  private static final ThreadLocal<CallingIdentity> CALLING = new ThreadLocal<>();

  static CallingIdentity setCallingIdentity(int uid, int pid) {
    CallingIdentity prev = CALLING.get();
    CALLING.set(new CallingIdentity(uid, pid));
    return prev;
  }

  static void restoreCallingIdentity(CallingIdentity prev) {
    if (prev == null) CALLING.remove();
    else CALLING.set(prev);
  }

  private static final class Caller {
    final int uid;
    boolean cleared;
    Caller(int uid) { this.uid = uid; }
  }
  private static final ThreadLocal<Caller> CALLER = new ThreadLocal<>();

  static final int SHELL = 2000;

  /** Whether the call being served comes from the shell, and has not cleared its identity. */
  static boolean fromShell() {
    Caller c = CALLER.get();
    return c != null && c.uid == SHELL && !c.cleared;
  }

  /** Runs {@code action} with {@code Binder.getCallingUid()} returning {@code uid}. */
  static void runWithCallingUid(int uid, Runnable action) {
    Caller prev = CALLER.get();
    CALLER.set(new Caller(uid));
    try {
      action.run();
    } finally {
      if (prev == null) CALLER.remove();
      else CALLER.set(prev);
    }
  }

  /** A host-side binder implementation that handles guest {@code transact} calls directly. */
  interface HostHandler {
    boolean onTransact(int code, Obj data, Obj reply, int flags);
  }

  /** handler: the binder of a Messenger made from it. */
  private static final class Local {
    Object face;
    String descriptor;
    Obj handler;
    Obj side; // the loader of who made the Messenger, where a plugin runs in the guest
    ServicePlugins.Endpoint external;
    HostHandler host;
  }
  private record Receiver(Obj handler, Obj target) {}
  private static final class Callbacks {
    final Map<Object, Object[]> known = new LinkedHashMap<>(); // binder -> callback, cookie
    List<Object[]> broadcast;
    boolean killed;
  }

  private Binders() {}

  /** Types whose copy in a Parcel still reaches the original. */
  static boolean shared(String type) { return type.equals(MESSENGER) || type.equals(Descriptors.PFD) || type.equals(PendingIntents.TYPE); }

  static Object call(Vm vm, String owner, String method, Obj self, Object[] a) {
    return switch (owner) {
      case MESSENGER -> messenger(vm, method, self, a);
      case RECEIVER -> receiver(vm, method, self, a);
      case CALLBACKS -> callbacks(vm, method, self, a);
      case UUID -> uuid(vm, method, self, a);
      default -> binder(vm, method, self, a);
    };
  }

  static Obj external(Vm vm, ServicePlugins.Endpoint endpoint) {
    Local local = new Local();
    local.external = endpoint;
    local.descriptor = endpoint.descriptor();
    Obj binder = vm.allocate(BINDER);
    binder.data = local;
    return binder;
  }

  static Obj host(Vm vm, String descriptor, HostHandler handler) {
    Local local = new Local();
    local.descriptor = descriptor;
    local.host = handler;
    Obj binder = vm.allocate(BINDER);
    binder.data = local;
    return binder;
  }

  private static Local local(Obj self) { return self.data instanceof Local l ? l : new Local(); }

  private static Object binder(Vm vm, String method, Obj self, Object[] a) {
    if (vm.processes != null && self != null && self.data instanceof ArtBinders.Proxy proxy) {
      return switch (method) {
        case "queryLocalInterface(" + S + ")" + FACE -> null;
        case "getInterfaceDescriptor()" + S -> proxy.descriptor();
        case "transact(I" + PARCEL + PARCEL + "I)Z" -> {
          Parcels data = a[1] == null ? new Parcels() : Parcels.of(a[1]);
          Parcels reply = a[2] == null ? null : Parcels.of(a[2]);
          boolean ok = proxy.transact((int) a[0], data, reply, (int) a[3]);
          if (reply != null) reply.setPosition(0);
          yield ok ? 1 : 0;
        }
        case "isBinderAlive()Z" -> proxy.isAlive() ? 1 : 0;
        case "pingBinder()Z" -> proxy.ping() ? 1 : 0;
        case "linkToDeath(" + DEATH + "I)V" -> { proxy.linkToDeath(a[0]); yield null; }
        case "unlinkToDeath(" + DEATH + "I)Z" -> proxy.unlinkToDeath(a[0]) ? 1 : 0;
        default -> Platform.MISSING;
      };
    }
    switch (method) {
      case "<init>()V", "<init>(" + S + ")V" -> {
        Local made = new Local();
        if (a.length == 1) made.descriptor = (String) a[0];
        self.data = made;
      }
      case "attachInterface(" + FACE + S + ")V" -> { local(self).face = a[0]; local(self).descriptor = (String) a[1]; }
      case "queryLocalInterface(" + S + ")" + FACE -> { return Objects.equals(local(self).descriptor, a[0]) ? local(self).face : null; }
      case "getInterfaceDescriptor()" + S -> { return local(self).descriptor; }
      case "transact(I" + PARCEL + PARCEL + "I)Z" -> {
        if (a[1] != null) vm.call(a[1], "setDataPosition", "(I)V", 0);
        Object done = vm.call(self, "onTransact", "(I" + PARCEL + PARCEL + "I)Z", a);
        if (a[2] != null) vm.call(a[2], "setDataPosition", "(I)V", 0);
        return done;
      }
      case "onTransact(I" + PARCEL + PARCEL + "I)Z" -> {
        Local l = local(self);
        if (l.host != null) {
          return l.host.onTransact((int) a[0], (Obj) a[1], (Obj) a[2], (int) a[3]) ? 1 : 0;
        }
        ServicePlugins.Endpoint endpoint = l.external;
        if (endpoint != null) {
          ServicePlugins plugins = vm.framework.plugins;
          if (plugins == null) throw Platform.error(vm, "Landroid/os/DeadObjectException;", "plugin closed");
          try {
            return endpoint.transact((int) a[0], plugins.parcel((Obj) a[1]), plugins.parcel((Obj) a[2]), (int) a[3]) ? 1 : 0;
          } catch (Vm.Thrown e) {
            throw e;
          } catch (RuntimeException e) {
            throw new Vm.Thrown(e);
          } catch (Exception e) {
            throw Platform.error(vm, "Landroid/os/RemoteException;", e.getMessage());
          }
        }
        if ((int) a[0] == IMESSENGER_SEND && l.handler != null && a[1] instanceof Obj data) {
          vm.call(data, "enforceInterface", "(" + S + ")V", "android.os.IMessenger");
          if ((int) vm.call(data, "readInt", "()I") != 0) {
            Obj msg = (Obj) Parcels.of(data).readPlatform(vm, Loopers.MESSAGE);
            if (msg != null) vm.call(l.handler, "sendMessage", "(" + Loopers.MESSAGE + ")Z", msg);
          }
          return 1;
        }
        if ((int) a[0] != INTERFACE) return 0;
        vm.call(a[2], "writeString", "(" + S + ")V", vm.call(self, "getInterfaceDescriptor", "()" + S));
        return 1;
      }
      case "isBinderAlive()Z", "pingBinder()Z" -> { return 1; }
      // Local binders share the lifetime of their clients. Remote recipients are handled above.
      case "linkToDeath(" + DEATH + "I)V" -> {}
      case "unlinkToDeath(" + DEATH + "I)Z" -> { return 1; }
      case "getCallingUid()I" -> {
        Caller plugin = CALLER.get();
        if (plugin != null) return plugin.cleared ? Processes.uid(vm) : plugin.uid;
        CallingIdentity id = CALLING.get();
        return id != null ? id.uid : Processes.uid(vm);
      }
      case "getCallingPid()I" -> {
        CallingIdentity id = CALLING.get();
        return id != null ? id.pid : Processes.pid();
      }
      case "getCallingUserHandle()Landroid/os/UserHandle;" -> { return vm.callStatic("Landroid/os/Process;", "myUserHandle", "()Landroid/os/UserHandle;"); }
      case "clearCallingIdentity()J" -> {
        Caller plugin = CALLER.get();
        if (plugin != null) {
          int uid = plugin.cleared ? Processes.uid(vm) : plugin.uid;
          plugin.cleared = true;
          return (long) uid << 32 | (Processes.pid() & 0xffffffffL);
        }
        CallingIdentity cur = CALLING.get();
        int u = cur != null ? cur.uid : Processes.uid(vm);
        int p = cur != null ? cur.pid : Processes.pid();
        CALLING.set(new CallingIdentity(Processes.uid(vm), Processes.pid()));
        return ((long) u << 32) | (p & 0xffffffffL);
      }
      case "restoreCallingIdentity(J)V" -> {
        long token = (long) a[0];
        Caller plugin = CALLER.get();
        if (plugin != null) plugin.cleared = (int) (token >>> 32) != plugin.uid;
        else CALLING.set(new CallingIdentity((int) (token >>> 32), (int) token));
      }
      case "restoreCallingWorkSource(J)V", "flushPendingCommands()V" -> {}
      case "clearCallingWorkSource()J", "setCallingWorkSourceUid(I)J" -> { return -1L; }
      case "getCallingWorkSourceUid()I" -> { return -1; }
      case "getSuggestedMaxIpcSizeBytes()I" -> { return 64 * 1024; }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  /** The binder of messages to a handler: one per handler, as Handler.getIMessenger gives. */
  private static Obj binderOf(Vm vm, Obj handler) {
    synchronized (handler) {
      if (handler.fields != null && handler.fields.get("binder") instanceof Obj known) return known;
      Obj made = vm.allocate(BINDER);
      Local local = new Local();
      local.descriptor = "android.os.IMessenger";
      local.handler = handler;
      if (vm.framework.guestPlugins != null) local.side = vm.framework.guestPlugins.side();
      made.data = local;
      Beans.set(handler, "binder", made);
      return made;
    }
  }

  private static Object messenger(Vm vm, String method, Obj self, Object[] a) {
    if (method.startsWith("readMessengerOrNullFromParcel")) {
      Obj binder = (Obj) vm.call(a[0], "readStrongBinder", "()" + IBINDER);
      if (binder == null) return null;
      Obj made = vm.allocate(MESSENGER);
      made.data = binder;
      return made;
    }
    if (method.startsWith("writeMessengerOrNullToParcel"))
      return vm.call(a[1], "writeStrongBinder", "(" + IBINDER + ")V", a[0] == null ? null : ((Obj) a[0]).data);
    if (self == null) return Platform.MISSING;
    switch (method) {
      case "<init>(" + HANDLER + ")V" -> self.data = binderOf(vm, (Obj) Objects.requireNonNull(a[0]));
      case "<init>(" + IBINDER + ")V" -> self.data = a[0];
      case "getBinder()" + IBINDER -> { return self.data; }
      case "equals(" + OBJ + ")Z" -> { return a[0] instanceof Obj o && o.type.equals(MESSENGER) && o.data == self.data ? 1 : 0; }
      case "hashCode()I" -> { return System.identityHashCode(self.data); }
      case "describeContents()I" -> { return 0; }
      case "send(Landroid/os/Message;)V" -> {
        Obj binder = self.data instanceof Obj b ? b : null;
        Obj handler = binder != null ? local(binder).handler : null;
        if (handler != null) {
          if (vm.framework.guestPlugins != null && a[0] instanceof Obj message && message.fields != null && message.fields.get("data") instanceof Obj kept)
            message.fields.put("data", vm.framework.guestPlugins.crossing(kept, local(binder).side));
          vm.call(handler, "sendMessage", "(Landroid/os/Message;)Z", a[0]);
        } else if (binder != null) {
          Obj data = (Obj) vm.callStatic(PARCEL, "obtain", "()" + PARCEL);
          try {
            vm.call(data, "writeInterfaceToken", "(" + S + ")V", "android.os.IMessenger");
            if (a[0] != null) {
              vm.call(data, "writeInt", "(I)V", 1);
              Parcels.write(vm, Loopers.MESSAGE, (Obj) a[0], Parcels.of(data), 0);
            } else {
              vm.call(data, "writeInt", "(I)V", 0);
            }
            vm.call(binder, "transact", "(I" + PARCEL + PARCEL + "I)Z", IMESSENGER_SEND, data, null, 1);
          } finally {
            vm.call(data, "recycle", "()V");
          }
        } else {
          throw new UnsupportedOperationException("Messenger to a binder of another kind");
        }
      }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static Object receiver(Vm vm, String method, Obj self, Object[] a) {
    switch (method) {
      case "<init>(" + HANDLER + ")V" -> self.data = new Receiver((Obj) a[0], self);
      case "send(I" + Extras.BUNDLE + ")V" -> {
        Receiver to = (Receiver) self.data;
        if (vm.framework.guestPlugins != null) a[1] = vm.framework.guestPlugins.crossing((Obj) a[1], vm.loaders.defining(to.target.type));
        if (to.handler == null) vm.call(to.target, "onReceiveResult", "(I" + Extras.BUNDLE + ")V", a);
        else vm.call(to.handler, "post", "(Ljava/lang/Runnable;)Z", Tasks.of(() -> vm.call(to.target, "onReceiveResult", "(I" + Extras.BUNDLE + ")V", a)));
      }
      case "onReceiveResult(I" + Extras.BUNDLE + ")V" -> {}
      case "describeContents()I" -> { return 0; }
      default -> { return Platform.MISSING; }
    }
    return null;
  }

  private static Object binderOfFace(Vm vm, Object callback) { return vm.call(callback, "asBinder", "()" + IBINDER); }

  private static Object callbacks(Vm vm, String method, Obj self, Object[] a) {
    if (method.equals("<init>()V")) { self.data = new Callbacks(); return null; }
    if (!(self.data instanceof Callbacks all)) return Platform.MISSING;
    synchronized (all) {
      switch (method) {
        case "register(" + FACE + ")Z" -> { return vm.call(self, "register", "(" + FACE + OBJ + ")Z", a[0], null); }
        case "register(" + FACE + OBJ + ")Z" -> {
          if (all.killed) return 0;
          all.known.put(binderOfFace(vm, a[0]), a.clone());
          return 1;
        }
        case "unregister(" + FACE + ")Z" -> { return all.known.remove(binderOfFace(vm, a[0])) != null ? 1 : 0; }
        case "kill()V" -> { all.known.clear(); all.killed = true; }
        case "beginBroadcast()I" -> {
          if (all.broadcast != null) throw new Vm.Thrown(new IllegalStateException("beginBroadcast() called while already in a broadcast"));
          all.broadcast = new ArrayList<>(all.known.values());
          return all.broadcast.size();
        }
        case "finishBroadcast()V" -> {
          if (all.broadcast == null) throw new Vm.Thrown(new IllegalStateException("finishBroadcast() called outside of a broadcast"));
          all.broadcast = null;
        }
        case "getBroadcastItem(I)" + FACE -> { return all.broadcast.get((int) a[0])[0]; }
        case "getBroadcastCookie(I)" + OBJ -> { return all.broadcast.get((int) a[0])[1]; }
        case "getRegisteredCallbackCount()I" -> { return all.killed ? 0 : all.known.size(); }
        case "getRegisteredCallbackItem(I)" + FACE -> { return new ArrayList<>(all.known.values()).get((int) a[0])[0]; }
        case "getRegisteredCallbackCookie(I)" + OBJ -> { return new ArrayList<>(all.known.values()).get((int) a[0])[1]; }
        case "onCallbackDied(" + FACE + ")V", "onCallbackDied(" + FACE + OBJ + ")V" -> {}
        default -> { return Platform.MISSING; }
      }
    }
    return null;
  }

  private static Object uuid(Vm vm, String method, Obj self, Object[] a) {
    switch (method) {
      case "fromString(" + S + ")" + UUID -> {
        Obj made = vm.allocate(UUID);
        made.data = java.util.UUID.fromString((String) a[0]);
        return made;
      }
      case "<init>(Ljava/util/UUID;)V" -> self.data = Interpreter.identity(a[0]);
      case "getUuid()Ljava/util/UUID;" -> { return self.data; }
      case "equals(" + OBJ + ")Z" -> { return a[0] instanceof Obj o && o.type.equals(UUID) && o.data.equals(self.data) ? 1 : 0; }
      case "hashCode()I" -> { return self.data.hashCode(); }
      case "toString()" + S -> { return self.data.toString(); }
      case "describeContents()I" -> { return 0; }
      default -> { return Platform.MISSING; }
    }
    return null;
  }
}
