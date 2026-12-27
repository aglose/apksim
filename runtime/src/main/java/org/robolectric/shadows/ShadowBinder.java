package org.robolectric.shadows;

// apksim's copy of Robolectric 4.18.1's ShadowBinder, ahead of it on the class path. Two changes:
// (1) implements Binder.clearCallingIdentity() and Binder.restoreCallingIdentity(long) (unshadowed native no-ops in
// Robolectric), updating callingIdsByThread to the current package's own UID/PID and restoring on exit;
// (2) getCallingUid() falls back to DesktopIpc.uidOf(DesktopIpc.currentPackage()) when DesktopIpc.active is true and
// no cross-UID calling identity is set on the current thread. Here because five Robolectric shadows
// (ShadowCameraManager$ShadowCameraManagerGlobal, ShadowSecureElementService, ShadowUwbAdapterStateListener,
// ShadowIAppOpsService$ShadowStub, ShadowRotationWatcher) and apksim's MediaHttp and ShadowSimInteractionClient
// extend org.robolectric.shadows.ShadowBinder.

import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.Process;
import android.os.RemoteException;
import android.os.UserHandle;
import dev.apksim.DesktopIpc;
import java.lang.ref.WeakReference;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.WeakHashMap;
import javax.annotation.Nullable;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.annotation.RealObject;
import org.robolectric.annotation.Resetter;

@Implements(Binder.class)
public class ShadowBinder {
  @RealObject Binder realObject;

  private static Integer callingUid;
  private static Integer callingPid;
  private static UserHandle callingUserHandle;
  private static final Map<Thread, CallingIdentity> callingIdsByThread =
      Collections.synchronizedMap(new WeakHashMap<>());

  private record SavedIdentity(long token, CallingIdentity prev) {}

  private static final ThreadLocal<ArrayDeque<SavedIdentity>> clearedIdentities = new ThreadLocal<>();

  private final List<WeakReference<IBinder.DeathRecipient>> deathRecipients = new ArrayList<>();

  @Implementation
  protected boolean transact(int code, Parcel data, Parcel reply, int flags) throws RemoteException {
    if (data != null) {
      data.setDataPosition(0);
    }
    boolean result;
    try {
      result = new ShadowBinderBridge(realObject).onTransact(code, data, reply, flags);
    } catch (RemoteException e) {
      throw e;
    } catch (Exception e) {
      result = true;
      if (reply != null) {
        reply.writeException(e);
      }
    }
    if (reply != null) {
      reply.setDataPosition(0);
    }
    return result;
  }

  @Implementation
  protected void linkToDeath(IBinder.DeathRecipient recipient, int flags) {
    deathRecipients.add(new WeakReference<>(recipient));
  }

  @Implementation
  protected boolean unlinkToDeath(IBinder.DeathRecipient recipient, int flags) {
    WeakReference<IBinder.DeathRecipient> itemToRemove = null;
    for (WeakReference<IBinder.DeathRecipient> ref : deathRecipients) {
      if (ref.get() == recipient) {
        itemToRemove = ref;
        break;
      }
    }
    if (itemToRemove != null) {
      deathRecipients.remove(itemToRemove);
      return true;
    }
    return false;
  }

  @Implementation
  protected static int getCallingPid() {
    CallingIdentity tlIdentity = callingIdsByThread.get(Thread.currentThread());
    if (tlIdentity != null) {
      return tlIdentity.pid;
    }
    if (callingPid != null) {
      return callingPid;
    }
    return Process.myPid();
  }

  @Implementation
  protected static int getCallingUid() {
    CallingIdentity tlIdentity = callingIdsByThread.get(Thread.currentThread());
    if (tlIdentity != null) {
      return tlIdentity.uid;
    }
    if (callingUid != null) {
      return callingUid;
    }
    return ownUid();
  }

  @Implementation(minSdk = 29)
  protected static int getCallingUidOrThrow() {
    CallingIdentity tlIdentity = callingIdsByThread.get(Thread.currentThread());
    if (tlIdentity != null) {
      return tlIdentity.uid;
    }
    if (callingUid != null) {
      return callingUid;
    }
    throw new IllegalStateException("Thread is not in a binder transcation");
  }

  @Implementation
  protected static UserHandle getCallingUserHandle() {
    CallingIdentity tlIdentity = callingIdsByThread.get(Thread.currentThread());
    if (tlIdentity != null) {
      return tlIdentity.userHandle;
    }
    if (callingUserHandle != null) {
      return callingUserHandle;
    }
    return Process.myUserHandle();
  }

  private static int ownUid() {
    if (DesktopIpc.active) {
      String pkg = DesktopIpc.currentPackage();
      if (pkg != null) {
        int uid = DesktopIpc.uidOf(pkg);
        if (uid >= 0) return uid;
      }
    }
    return Process.myUid();
  }

  @Implementation
  protected static long clearCallingIdentity() {
    int uid = getCallingUid();
    int pid = getCallingPid();
    long token = (((long) uid) << 32) | (pid & 0xffffffffL);
    int selfUid = ownUid();
    int selfPid = Process.myPid();
    CallingIdentity selfId = CallingIdentity.newBuilder()
        .setUid(selfUid)
        .setPid(selfPid)
        .setUserHandle(UserHandle.getUserHandleForUid(selfUid))
        .build();
    CallingIdentity prev = setCallingIdentityForCurrentThread(selfId);
    ArrayDeque<SavedIdentity> stack = clearedIdentities.get();
    if (stack == null) {
      stack = new ArrayDeque<>();
      clearedIdentities.set(stack);
    }
    stack.push(new SavedIdentity(token, prev));
    return token;
  }

  @Implementation
  protected static void restoreCallingIdentity(long token) {
    ArrayDeque<SavedIdentity> stack = clearedIdentities.get();
    if (stack != null && !stack.isEmpty() && stack.peek().token() == token) {
      SavedIdentity saved = stack.pop();
      if (stack.isEmpty()) clearedIdentities.remove();
      setCallingIdentityForCurrentThread(saved.prev());
      return;
    }
    int uid = (int) (token >>> 32);
    int pid = (int) token;
    CallingIdentity restored = CallingIdentity.newBuilder()
        .setUid(uid)
        .setPid(pid)
        .setUserHandle(UserHandle.getUserHandleForUid(uid))
        .build();
    setCallingIdentityForCurrentThread(restored);
  }

  public List<IBinder.DeathRecipient> getDeathRecipients() {
    return deathRecipients.stream().map(WeakReference::get).filter(Objects::nonNull).toList();
  }

  public static void setCallingPid(int pid) {
    ShadowBinder.callingPid = pid;
  }

  public static void setCallingUid(int uid) {
    ShadowBinder.callingUid = uid;
  }

  public static void setCallingUserHandle(UserHandle userHandle) {
    ShadowBinder.callingUserHandle = userHandle;
  }

  @Nullable
  public static CallingIdentity setCallingIdentityForCurrentThread(@Nullable CallingIdentity identity) {
    if (identity == null) {
      return callingIdsByThread.remove(Thread.currentThread());
    }
    return callingIdsByThread.put(Thread.currentThread(), identity);
  }

  @Resetter
  public static void reset() {
    ShadowBinder.callingPid = null;
    ShadowBinder.callingUid = null;
    ShadowBinder.callingUserHandle = null;
    callingIdsByThread.clear();
    clearedIdentities.remove();
  }

  public static final class CallingIdentity {
    private final int uid;
    private final int pid;
    private final UserHandle userHandle;

    private CallingIdentity(Builder builder) {
      this.uid = builder.uid;
      this.pid = builder.pid;
      this.userHandle = builder.userHandle;
    }

    public int getUid() {
      return uid;
    }

    public int getPid() {
      return pid;
    }

    public UserHandle getUserHandle() {
      return userHandle;
    }

    public static Builder newBuilder() {
      return new Builder();
    }

    public Builder toBuilder() {
      return new Builder(this);
    }

    @Override
    public boolean equals(Object o) {
      if (this == o) return true;
      if (!(o instanceof CallingIdentity that)) return false;
      return uid == that.uid && pid == that.pid && Objects.equals(userHandle, that.userHandle);
    }

    @Override
    public int hashCode() {
      return Objects.hash(uid, pid, userHandle);
    }

    @Override
    public String toString() {
      return "CallingIdentity{uid=" + uid + ", pid=" + pid + ", userHandle=" + userHandle + "}";
    }

    public static final class Builder {
      private int uid = Process.myUid();
      private int pid = Process.myPid();
      private UserHandle userHandle = Process.myUserHandle();

      private Builder() {}

      private Builder(CallingIdentity identity) {
        this.uid = identity.uid;
        this.pid = identity.pid;
        this.userHandle = identity.userHandle;
      }

      public Builder setUid(int uid) {
        this.uid = uid;
        return this;
      }

      public Builder setPid(int pid) {
        this.pid = pid;
        return this;
      }

      public Builder setUserHandle(UserHandle userHandle) {
        this.userHandle = Objects.requireNonNull(userHandle);
        return this;
      }

      public CallingIdentity build() {
        return new CallingIdentity(this);
      }
    }
  }
}
