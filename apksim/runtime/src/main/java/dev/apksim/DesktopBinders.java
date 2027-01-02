package dev.apksim;

import android.content.Intent;
import android.os.Bundle;
import android.os.DeadObjectException;
import android.os.IBinder;
import android.os.IInterface;
import android.os.Parcel;
import android.os.Parcelable;
import android.os.Process;
import android.os.RemoteException;
import android.os.UserHandle;
import java.io.FileDescriptor;
import java.io.IOException;
import java.lang.ref.WeakReference;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.robolectric.shadows.ShadowBinder;

/**
 * In-JVM Binder IPC across desktop packages: wraps cross-app {@link IBinder}s in {@link DesktopBinderProxy} instances
 * that force AIDL Parcel marshalling, execute transactions on a dedicated daemon binder pool (sync) or per-binder
 * serial FIFO queue (oneway), propagate virtual calling UIDs, copy Parcels across class loaders while preserving
 * in-JVM {@code ParcelFileDescriptor}s (including pipes and unlinked temp files), wrap/unwrap nested {@link IBinder}s
 * bidirectionally, and fire {@link IBinder.DeathRecipient} callbacks on owner teardown.
 */
final class DesktopBinders {
  private static final ExecutorService POOL = Executors.newCachedThreadPool(r -> {
    Thread t = new Thread(r, "apksim-desktop-binder");
    t.setDaemon(true);
    return t;
  });

  /** Live proxies grouped by owner package (weakly referenced so unused proxies can be collected). */
  private static final Map<String, List<WeakReference<DesktopBinderProxy>>> BY_OWNER = new HashMap<>();

  private DesktopBinders() {}

  /**
   * Returns an {@link IBinder} suitable for {@code callerPkg} to invoke {@code real} owned by {@code ownerPkg}.
   * Same-package, or an owner that is not known (empty), returns the raw binder; returning a proxy to its own owner
   * unwraps it back to the original binder.
   */
  static IBinder proxy(IBinder real, String ownerPkg, String callerPkg) {
    if (real == null) return null;
    if (real instanceof DesktopBinderProxy p) {
      if (p.ownerPkg.equals(callerPkg)) return p.real;
      return proxy(p.real, p.ownerPkg, callerPkg);
    }
    if (ownerPkg == null || ownerPkg.isEmpty() || callerPkg == null || ownerPkg.equals(callerPkg)) return real;
    synchronized (BY_OWNER) {
      List<WeakReference<DesktopBinderProxy>> list = BY_OWNER.computeIfAbsent(ownerPkg, k -> new ArrayList<>());
      for (Iterator<WeakReference<DesktopBinderProxy>> it = list.iterator(); it.hasNext(); ) {
        DesktopBinderProxy existing = it.next().get();
        if (existing == null || existing.dead) {
          it.remove();
        } else if (existing.real == real && existing.callerPkg.equals(callerPkg)) {
          return existing;
        }
      }
      DesktopBinderProxy created = new DesktopBinderProxy(real, ownerPkg, callerPkg);
      list.add(new WeakReference<>(created));
      return created;
    }
  }

  /** Marks all proxies owned by {@code pkg} dead and fires their {@link IBinder.DeathRecipient}s on the binder pool. */
  static void teardown(String pkg) {
    if (pkg == null) return;
    List<DesktopBinderProxy> dying = new ArrayList<>();
    synchronized (BY_OWNER) {
      List<WeakReference<DesktopBinderProxy>> list = BY_OWNER.remove(pkg);
      if (list != null) {
        for (WeakReference<DesktopBinderProxy> ref : list) {
          DesktopBinderProxy p = ref.get();
          if (p != null) dying.add(p);
        }
      }
      // Drop dead caller references from other owners so a crashed caller doesn't receive late binderDied callbacks.
      for (List<WeakReference<DesktopBinderProxy>> other : BY_OWNER.values()) {
        other.removeIf(ref -> {
          DesktopBinderProxy p = ref.get();
          return p == null || p.dead || pkg.equals(p.callerPkg);
        });
      }
    }
    for (DesktopBinderProxy p : dying) p.die();
  }

  static void clear() {
    List<DesktopBinderProxy> dying = new ArrayList<>();
    synchronized (BY_OWNER) {
      for (List<WeakReference<DesktopBinderProxy>> list : BY_OWNER.values()) {
        for (WeakReference<DesktopBinderProxy> ref : list) {
          DesktopBinderProxy p = ref.get();
          if (p != null) dying.add(p);
        }
      }
      BY_OWNER.clear();
    }
    for (DesktopBinderProxy p : dying) p.die();
  }

  /**
   * Parcel-copies an {@link Intent} across apps so Parcelables, nested {@link IBinder}s, and PFDs cross class loader
   * and package boundaries cleanly.
   */
  static Intent copyIntent(Intent src, String senderPkg, String receiverPkg) {
    if (src == null) return null;
    if (senderPkg == null || receiverPkg == null || senderPkg.equals(receiverPkg)) {
      return new Intent(src);
    }
    Intent copy = copy(src, Intent.CREATOR, senderPkg, receiverPkg);
    ClassLoader loader = DesktopIpc.loaderOf(receiverPkg);
    if (loader != null) copy.setExtrasClassLoader(loader);
    return copy;
  }

  /** The same for a Bundle that goes with a provider call, or comes back from one. Within an app it is handed on as it is. */
  static Bundle copyBundle(Bundle src, String senderPkg, String receiverPkg) {
    if (src == null || senderPkg == null || receiverPkg == null || senderPkg.equals(receiverPkg)) return src;
    Bundle copy = copy(src, Bundle.CREATOR, senderPkg, receiverPkg);
    ClassLoader loader = DesktopIpc.loaderOf(receiverPkg);
    if (loader != null) copy.setClassLoader(loader);
    return copy;
  }

  private static <T extends Parcelable> T copy(T src, Parcelable.Creator<T> creator, String senderPkg, String receiverPkg) {
    Parcel p1 = Parcel.obtain();
    Parcel p2 = Parcel.obtain();
    try {
      src.writeToParcel(p1, 0);
      copyParcel(p1, p2, senderPkg, receiverPkg);
      return creator.createFromParcel(p2);
    } finally {
      p1.recycle();
      p2.recycle();
    }
  }

  // ---------------------------------------------------------------- proxy

  private record SyncResult(boolean ok, Parcel reply) {}

  static final class DesktopBinderProxy implements IBinder {
    final IBinder real;
    final String ownerPkg;
    final String callerPkg;
    volatile boolean dead;
    private final List<DeathRecipient> recipients = new ArrayList<>();
    private final ArrayDeque<Runnable> onewayQueue = new ArrayDeque<>();
    private boolean onewayRunning;

    DesktopBinderProxy(IBinder real, String ownerPkg, String callerPkg) {
      this.real = real;
      this.ownerPkg = ownerPkg;
      this.callerPkg = callerPkg;
    }

    private void enqueueOneway(Runnable task) {
      boolean start;
      synchronized (onewayQueue) {
        onewayQueue.addLast(task);
        start = !onewayRunning;
        if (start) onewayRunning = true;
      }
      if (start) POOL.execute(this::drainOneway);
    }

    private void drainOneway() {
      while (true) {
        Runnable next;
        synchronized (onewayQueue) {
          next = onewayQueue.pollFirst();
          if (next == null) {
            onewayRunning = false;
            return;
          }
        }
        try {
          next.run();
        } catch (Throwable t) {
          System.err.println("[apksim] oneway desktop binder task failed: " + t);
        }
      }
    }

    @Override
    public boolean transact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
      if (dead) throw new DeadObjectException("the app " + ownerPkg + " is gone");
      boolean oneWay = (flags & FLAG_ONEWAY) != 0;
      Parcel dataCopy = Parcel.obtain();
      try {
        if (data != null) copyParcel(data, dataCopy, callerPkg, ownerPkg);
      } catch (RuntimeException e) {
        dataCopy.recycle();
        throw e;
      }
      int callerUid = DesktopIpc.uidOf(callerPkg);
      if (callerUid < 0) callerUid = Process.myUid();
      ShadowBinder.CallingIdentity callerId = ShadowBinder.CallingIdentity.newBuilder()
          .setUid(callerUid)
          .setPid(Process.myPid())
          .setUserHandle(UserHandle.getUserHandleForUid(callerUid))
          .build();

      if (oneWay) {
        enqueueOneway(() -> {
          try {
            if (dead) return;
            runOnTarget(real, ownerPkg, callerId, code, dataCopy, null, flags);
          } catch (Throwable t) {
            System.err.println("[apksim] oneway binder call " + code + " to " + ownerPkg + " threw: " + t);
          } finally {
            dataCopy.recycle();
          }
        });
        return true;
      }

      CompletableFuture<SyncResult> future = new CompletableFuture<>();
      POOL.execute(() -> {
        Parcel targetReply = Parcel.obtain();
        try {
          if (dead) {
            targetReply.recycle();
            future.completeExceptionally(new DeadObjectException("the app " + ownerPkg + " is gone"));
            return;
          }
          boolean ok = runOnTarget(real, ownerPkg, callerId, code, dataCopy, targetReply, flags);
          future.complete(new SyncResult(ok, targetReply));
        } catch (Throwable t) {
          targetReply.recycle();
          future.completeExceptionally(t);
        } finally {
          dataCopy.recycle();
        }
      });

      SyncResult res;
      try {
        res = future.get();
      } catch (InterruptedException e) {
        Thread.currentThread().interrupt();
        throw new DeadObjectException("interrupted waiting for desktop binder reply from " + ownerPkg);
      } catch (ExecutionException e) {
        Throwable cause = e.getCause();
        if (cause instanceof RemoteException re) throw re;
        if (cause instanceof Error err) throw err;
        RemoteException re = new RemoteException("desktop binder call " + code + " to " + ownerPkg + " failed: " + cause);
        re.initCause(cause);
        throw re;
      }

      try {
        if (reply != null) {
          copyParcel(res.reply, reply, ownerPkg, callerPkg);
        }
        return res.ok;
      } finally {
        res.reply.recycle();
      }
    }

    private static boolean runOnTarget(IBinder real, String ownerPkg, ShadowBinder.CallingIdentity callerId,
        int code, Parcel data, Parcel reply, int flags) throws Exception {
      ShadowBinder.CallingIdentity prev = ShadowBinder.setCallingIdentityForCurrentThread(callerId);
      try {
        return DesktopIpc.withPackage(ownerPkg, () -> real.transact(code, data, reply, flags));
      } finally {
        ShadowBinder.setCallingIdentityForCurrentThread(prev);
      }
    }

    @Override
    public String getInterfaceDescriptor() throws RemoteException {
      Parcel data = Parcel.obtain();
      Parcel reply = Parcel.obtain();
      try {
        transact(INTERFACE_TRANSACTION, data, reply, 0);
        return reply.readString();
      } finally {
        data.recycle();
        reply.recycle();
      }
    }

    @Override
    public boolean pingBinder() {
      return !dead && real.pingBinder();
    }

    @Override
    public boolean isBinderAlive() {
      return !dead && real.isBinderAlive();
    }

    @Override
    public IInterface queryLocalInterface(String descriptor) {
      return null;
    }

    @Override
    public void dump(FileDescriptor fd, String[] args) {}

    @Override
    public void dumpAsync(FileDescriptor fd, String[] args) {}

    @Override
    public void shellCommand(FileDescriptor in, FileDescriptor out, FileDescriptor err, String[] args,
        android.os.ShellCallback callback, android.os.ResultReceiver result) {}

    @Override
    public void linkToDeath(DeathRecipient recipient, int flags) throws RemoteException {
      if (dead) throw new DeadObjectException("the app " + ownerPkg + " is gone");
      synchronized (recipients) {
        if (dead) throw new DeadObjectException("the app " + ownerPkg + " is gone");
        recipients.add(recipient);
      }
    }

    @Override
    public boolean unlinkToDeath(DeathRecipient recipient, int flags) {
      synchronized (recipients) {
        return recipients.remove(recipient);
      }
    }

    void die() {
      List<DeathRecipient> told;
      synchronized (recipients) {
        if (dead) return;
        dead = true;
        told = new ArrayList<>(recipients);
        recipients.clear();
      }
      for (DeathRecipient r : told) {
        POOL.execute(() -> {
          try {
            DesktopIpc.withPackage(callerPkg, () -> r.binderDied(this));
          } catch (Throwable t) {
            System.err.println("[apksim] desktop binderDied threw: " + t);
          }
        });
      }
    }

    @Override
    public String toString() {
      return "DesktopBinderProxy{owner=" + ownerPkg + ", caller=" + callerPkg + "}";
    }
  }

  // ---------------------------------------------------------------- in-JVM Parcel copying

  /**
   * Copies {@code src} into {@code dst}, its binders translated between {@code senderPkg} and {@code receiverPkg} and
   * its file descriptors duplicated. A {@code ParcelFileDescriptor}'s transit id (a pipe, a file, an unlinked one) is
   * an int among the bytes, which the receiver, in the same JVM, reads as the sender would. Both Parcels hold it.
   */
  static void copyParcel(Parcel src, Parcel dst, String senderPkg, String receiverPkg) {
    try {
      ShadowSimParcel.buffer(dst).copyOf(ShadowSimParcel.buffer(src), b -> proxy(b, senderPkg, receiverPkg));
    } catch (IOException e) {
      throw new IllegalStateException("cannot copy desktop Parcel from " + senderPkg + " to " + receiverPkg + ": " + e, e);
    }
  }
}
