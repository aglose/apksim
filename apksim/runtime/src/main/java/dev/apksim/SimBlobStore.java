package dev.apksim;

import android.app.blob.BlobHandle;
import android.app.blob.BlobInfo;
import android.app.blob.BlobStoreManager;
import android.app.blob.IBlobCommitCallback;
import android.app.blob.IBlobStoreManager;
import android.app.blob.IBlobStoreSession;
import android.app.blob.LeaseInfo;
import android.os.LimitExceededException;
import android.os.ParcelFileDescriptor;
import android.os.ParcelableException;
import android.os.Process;
import android.os.RemoteCallback;
import android.os.RemoteException;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.file.Files;
import java.security.DigestInputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ThreadLocalRandom;

/**
 * BlobStoreManager's store for this app's blobs, with the answers of an API 37 emulator (docs/internals/robolectric-overrides.md
 * "Services Robolectric lacks"): a session is written, then committed, which checks the digest. The bytes are files
 * in the temporary folder, and the store ends with the process. Blobs are not shared with the other instances.
 */
final class SimBlobStore extends IBlobStoreManager.Default {
  private static final long QUOTA = 300L << 20;
  private static final int MAX_SESSIONS = 250;
  private static final int OPENED = 1;
  private static final int VALID = 5;
  private static final int INVALID = 4;
  private static final List<File> FILES = new ArrayList<>();

  private record Blob(File file, long size) {}

  private final Map<Long, Session> sessions = new HashMap<>();
  private final Map<BlobHandle, Blob> blobs = new HashMap<>();
  private final Map<BlobHandle, Long> leases = new LinkedHashMap<>();  // to when each lasts, 0: for good

  static void deleteFiles() {
    synchronized (FILES) {
      for (File f : FILES) f.delete();
      FILES.clear();
    }
  }

  private static File newFile() {
    try {
      File f = Files.createTempFile("apksim-blob", null).toFile();
      f.deleteOnExit();
      synchronized (FILES) {
        FILES.add(f);
      }
      return f;
    } catch (IOException e) {
      throw new ParcelableException(e);
    }
  }

  @Override public synchronized long createSession(BlobHandle handle, String pkg) {
    handle.assertIsValid();
    if (sessions.size() >= MAX_SESSIONS) {
      throw new ParcelableException(new LimitExceededException("Too many active sessions for the caller: " + sessions.size()));
    }
    long id = ThreadLocalRandom.current().nextLong(1, Long.MAX_VALUE);
    sessions.put(id, new Session(id, handle, newFile()));
    return id;
  }

  private Session session(long id) {
    Session s = sessions.get(id);
    if (s == null) throw new SecurityException("Session not found: " + id);
    return s;
  }

  @Override public synchronized IBlobStoreSession openSession(long id, String pkg) { return session(id); }
  @Override public synchronized void abandonSession(long id, String pkg) { session(id).abandon(); }

  private Blob blob(BlobHandle handle, String pkg) {
    handle.assertIsValid();
    Blob b = handle.isExpired() ? null : blobs.get(handle);
    if (b != null) return b;
    throw new SecurityException("Caller not allowed to access " + handle + "; callingUid=" + Process.myUid() + ", callingPackage=" + pkg);
  }

  @Override public synchronized ParcelFileDescriptor openBlob(BlobHandle handle, String pkg) {
    try {
      return ParcelFileDescriptor.open(blob(handle, pkg).file(), ParcelFileDescriptor.MODE_READ_ONLY);
    } catch (IOException e) {
      throw new ParcelableException(e);
    }
  }

  private Set<BlobHandle> leased() {
    long now = System.currentTimeMillis();
    leases.entrySet().removeIf(e -> (e.getValue() != 0 && e.getValue() <= now) || e.getKey().isExpired());
    return leases.keySet();
  }

  @Override public synchronized void acquireLease(BlobHandle handle, int descriptionId, CharSequence description, long expiry, String pkg) {
    Blob b = blob(handle, pkg);
    if (handle.expiryTimeMillis != 0 && expiry > handle.expiryTimeMillis) {
      throw new IllegalArgumentException("Lease expiry cannot be later than blobs expiry time");
    }
    if (!leased().contains(handle) && b.size() > getRemainingLeaseQuotaBytes(pkg)) {
      throw new ParcelableException(new LimitExceededException(
          "Total amount of data with an active lease is exceeding the max limit"));
    }
    leases.put(handle, expiry);
  }

  @Override public synchronized void releaseLease(BlobHandle handle, String pkg) {
    blob(handle, pkg);
    leases.remove(handle);
  }

  @Override public synchronized void releaseAllLeases(String pkg) { leases.clear(); }

  @Override public synchronized long getRemainingLeaseQuotaBytes(String pkg) {
    long used = 0;
    for (BlobHandle h : leased()) used += blobs.get(h).size();
    return Math.max(0, QUOTA - used);
  }

  @Override public synchronized List<BlobHandle> getLeasedBlobs(String pkg) { return new ArrayList<>(leased()); }
  @Override public void waitForIdle(RemoteCallback callback) { callback.sendResult(null); }
  @Override public LeaseInfo getLeaseInfo(BlobHandle handle, String pkg) { return null; }

  @Override public List<BlobInfo> queryBlobsForUser(int user) {
    throw new SecurityException("Only system uid is allowed to call queryBlobsForUser()");
  }

  @Override public void deleteBlob(long id) {
    throw new SecurityException("Only system uid is allowed to call deleteBlob()");
  }

  /** One blob being written. Calls on a session take the store's lock, as both change the store's maps. */
  private final class Session extends IBlobStoreSession.Default {
    private final long id;
    private final BlobHandle handle;
    private final File file;
    private final Set<String> packages = new HashSet<>();
    private boolean sameSignature;
    private boolean everyone;
    private int state = OPENED;

    Session(long id, BlobHandle handle, File file) {
      this.id = id;
      this.handle = handle;
      this.file = file;
    }

    private void opened(String what) {
      if (state != OPENED) {
        throw new IllegalStateException("Not allowed to " + what + " in state: <" + (state == VALID ? "verified_valid"
            : state == INVALID ? "verified_invalid" : "abandoned") + ">");
      }
    }

    @Override public ParcelFileDescriptor openWrite(long offset, long length) {
      synchronized (SimBlobStore.this) {
        opened("write");
        try (RandomAccessFile f = new RandomAccessFile(file, "rw")) {
          if (length > f.length()) f.setLength(length);  // allocated ahead, as StorageManager.allocateBytes does
          ParcelFileDescriptor out = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_WRITE);
          // Not Os.lseek, which Robolectric leaves without an effect. The stream is not closed: the descriptor is the app's.
          new FileOutputStream(out.getFileDescriptor()).getChannel().position(offset);
          return out;
        } catch (IOException e) {
          throw new ParcelableException(e);
        }
      }
    }

    @Override public ParcelFileDescriptor openRead() {
      synchronized (SimBlobStore.this) {
        opened("read");
        try {
          return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
        } catch (IOException e) {
          throw new ParcelableException(e);
        }
      }
    }

    @Override public long getSize() { return file.length(); }

    private static String key(String pkg, byte[] certificate) { return pkg + Arrays.toString(certificate); }

    @Override public void allowPackageAccess(String pkg, byte[] certificate) {
      synchronized (SimBlobStore.this) {
        opened("change access type");
        packages.add(key(pkg, certificate));
      }
    }
    @Override public void allowSameSignatureAccess() {
      synchronized (SimBlobStore.this) {
        opened("change access type");
        sameSignature = true;
      }
    }
    @Override public void allowPublicAccess() {
      synchronized (SimBlobStore.this) {
        opened("change access type");
        everyone = true;
      }
    }
    @Override public boolean isPackageAccessAllowed(String pkg, byte[] certificate) {
      synchronized (SimBlobStore.this) {
        opened("get access type");
        return packages.contains(key(pkg, certificate));
      }
    }
    @Override public boolean isSameSignatureAccessAllowed() {
      synchronized (SimBlobStore.this) {
        opened("get access type");
        return sameSignature;
      }
    }
    @Override public boolean isPublicAccessAllowed() {
      synchronized (SimBlobStore.this) {
        opened("get access type");
        return everyone;
      }
    }

    @Override public void close() {}

    @Override public void abandon() {
      synchronized (SimBlobStore.this) {
        opened("abandon");
        state = 0;
        sessions.remove(id);
        file.delete();
      }
    }

    /** The result is called back before this returns, on the app's executor. */
    @Override public void commit(IBlobCommitCallback callback) throws RemoteException {
      boolean ok;
      synchronized (SimBlobStore.this) {
        opened("commit");
        ok = !handle.isExpired() && Arrays.equals(digest(), handle.digest);
        state = ok ? VALID : INVALID;
        sessions.remove(id);
        if (ok) blobs.put(handle, new Blob(file, file.length()));
        else file.delete();
      }
      callback.onResult(ok ? BlobStoreManager.COMMIT_RESULT_SUCCESS : BlobStoreManager.COMMIT_RESULT_ERROR);
    }

    private byte[] digest() {
      try {
        MessageDigest md = MessageDigest.getInstance(handle.algorithm);
        try (DigestInputStream in = new DigestInputStream(Files.newInputStream(file.toPath()), md)) {
          in.transferTo(java.io.OutputStream.nullOutputStream());
        }
        return md.digest();
      } catch (IOException e) {
        throw new ParcelableException(e);
      } catch (NoSuchAlgorithmException e) {
        throw new IllegalArgumentException(e);
      }
    }
  }
}
