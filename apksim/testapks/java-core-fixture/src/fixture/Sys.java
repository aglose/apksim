package fixture;

import static fixture.Check.*;
import static android.system.OsConstants.*;

import android.content.Context;
import android.os.ParcelFileDescriptor;
import android.system.*;
import java.io.*;
import java.nio.ByteBuffer;
import java.util.Arrays;

/** android.system on the app's own files, pipes and process, and file rights. */
public final class Sys {
  private static void check(boolean value) { yes(value, "a check failed"); }
  interface Call { void run() throws Exception; }

  private static void errno(int errno, String message, Call call) throws Exception {
    try { call.run(); }
    catch (ErrnoException e) {
      same(errno, e.errno);
      if (message != null) same(message, e.getMessage());
      return;
    }
    throw new AssertionError("no error " + OsConstants.errnoName(errno));
  }

  public static void run(Context context) throws Throwable {
    File dir = new File(context.getFilesDir(), "sys");
    files(dir);
    descriptors(dir);
    rights(dir);
    process(context);
  }

  private static void files(File dir) throws Exception {
    String d = dir.getPath();
    errno(ENOENT, "open failed: ENOENT (No such file or directory)", () -> Os.open(d + "/a", O_RDONLY, 0));
    Os.mkdir(d, 0700);
    errno(EEXIST, null, () -> Os.mkdir(d, 0700));
    errno(ENOENT, null, () -> Os.mkdir(d + "/x/y", 0700));
    errno(EACCES, null, () -> Os.mkdir("/system/x", 0700));
    FileDescriptor fd = Os.open(d + "/a", O_CREAT | O_EXCL | O_RDWR | O_TRUNC, 0600);
    check(fd.valid());
    byte[] text = "hello world".getBytes("UTF-8"), in = new byte[20];
    same(11, Os.write(fd, text, 0, 11));
    same(0L, Os.lseek(fd, 0, SEEK_SET));
    same(5, Os.read(fd, in, 1, 5));
    same("hello", new String(in, 1, 5));
    same(5, Os.pread(fd, in, 0, 20, 6));
    same("world", new String(in, 0, 5));
    same(5L, Os.lseek(fd, 0, SEEK_CUR));
    same(0, Os.pread(fd, in, 0, 5, 100));
    ByteBuffer direct = ByteBuffer.allocateDirect(4);
    same(4, Os.read(fd, direct));
    same(0, direct.remaining());
    direct.flip();
    same((byte) ' ', direct.get());
    same(3, Os.pwrite(fd, ByteBuffer.wrap("HEY".getBytes()), 0));
    same(3, Os.writev(fd, new Object[]{"ab".getBytes(), ByteBuffer.wrap("cd".getBytes())}, new int[]{0, 1}, new int[]{2, 1}));
    StructStat s = Os.fstat(fd);
    same(12L, s.st_size);
    check(S_ISREG(s.st_mode) && !S_ISDIR(s.st_mode));
    same(0600, s.st_mode & 0777);
    same(Os.getuid(), s.st_uid);
    check(Math.abs(s.st_mtime - System.currentTimeMillis() / 1000) < 60);
    same(s.st_ino, Os.stat(d + "/a").st_ino);
    Os.ftruncate(fd, 3);
    same(3L, new File(d, "a").length());
    Os.posix_fallocate(fd, 0, 100);
    same(100L, new File(d, "a").length());
    Os.fsync(fd);
    FileDescriptor twin = Os.dup(fd);
    Os.lseek(fd, 1, SEEK_SET);
    Os.close(fd);
    check(!fd.valid());
    errno(EBADF, "read failed: EBADF (Bad file descriptor)", () -> Os.read(fd, in, 0, 1));
    same(1, Os.read(twin, in, 0, 1));
    same((byte) 'E', in[0]);
    Os.close(twin);
    errno(EEXIST, null, () -> Os.open(d + "/a", O_CREAT | O_EXCL | O_RDWR, 0600));
    FileDescriptor only = Os.open(d + "/a", O_RDONLY, 0);
    errno(EBADF, null, () -> Os.write(only, text, 0, 1));
    same(O_RDONLY, Os.fcntlInt(only, F_GETFL, 0) & O_ACCMODE);
    Os.close(only);
    FileDescriptor folder = Os.open(d, O_RDONLY, 0); // to sync a rename
    Os.fsync(folder);
    check(S_ISDIR(Os.fstat(folder).st_mode));
    errno(EISDIR, null, () -> Os.read(folder, in, 0, 1));
    Os.close(folder);
    errno(ENOTEMPTY, null, () -> Os.remove(d));
    Os.rename(d + "/a", d + "/b");
    errno(ENOENT, "stat failed: ENOENT (No such file or directory)", () -> Os.stat(d + "/a"));
    errno(ENOENT, null, () -> Os.rename(d + "/a", d + "/c"));
    check(Os.access(d + "/b", R_OK | W_OK));
    errno(EACCES, null, () -> Os.access(d + "/b", X_OK));
    StructStatVfs v = Os.statvfs(d);
    check(v.f_bavail > 0 && v.f_blocks >= v.f_bfree && v.f_namemax == 255);
    FileOutputStream out = new FileOutputStream(new File(d, "c"));
    out.write(text);
    same(11L, Os.fstat(out.getFD()).st_size);
    out.close();
    errno(EBADF, null, () -> Os.fstat(out.getFD()));
    FileDescriptor memory = Os.memfd_create("m", 0);
    FileDescriptor from = Os.open(d + "/c", O_RDONLY, 0);
    Int64Ref at = new Int64Ref(6);
    same(5L, Os.sendfile(memory, from, at, 100));
    same(11L, at.value);
    same(5L, Os.fstat(memory).st_size);
    Os.close(from);
    Os.close(memory);
  }

  private static void descriptors(File dir) throws Exception {
    FileDescriptor[] pipe = Os.pipe();
    StructPollfd p = new StructPollfd();
    p.fd = pipe[0];
    p.events = (short) POLLIN;
    same(0, Os.poll(new StructPollfd[]{p}, 5));
    Os.write(pipe[1], new byte[]{1, 2, 3}, 0, 3);
    same(1, Os.poll(new StructPollfd[]{p}, -1));
    same(POLLIN, (int) p.revents);
    byte[] in = new byte[8];
    same(3, Os.read(pipe[0], in, 0, 8));
    check(S_ISFIFO(Os.fstat(pipe[0]).st_mode));
    errno(ESPIPE, null, () -> Os.lseek(pipe[0], 0, SEEK_SET));
    FileDescriptor writer = Os.dup(pipe[1]);
    Os.close(pipe[1]);
    FileOutputStream out = new FileOutputStream(writer);
    out.write(9);
    out.close();
    FileInputStream stream = new FileInputStream(pipe[0]);
    same(9, stream.read());
    same(-1, stream.read()); // the last writer has gone
    errno(EBADF, null, () -> Os.write(pipe[0], in, 0, 1));

    ParcelFileDescriptor parcel = ParcelFileDescriptor.open(new File(dir, "c"), ParcelFileDescriptor.MODE_READ_ONLY);
    same(6L, Os.lseek(parcel.getFileDescriptor(), 6, SEEK_SET));
    ParcelFileDescriptor other = ParcelFileDescriptor.dup(parcel.getFileDescriptor());
    parcel.close();
    same(5, Os.read(other.getFileDescriptor(), in, 0, 8));
    same("world", new String(in, 0, 5));
    other.close();
    ParcelFileDescriptor[] pair = ParcelFileDescriptor.createPipe();
    Os.write(pair[1].getFileDescriptor(), new byte[]{7}, 0, 1);
    same(1, Os.read(pair[0].getFileDescriptor(), in, 0, 8));
    pair[0].close();
    pair[1].close();
    errno(EINVAL, null, () -> Os.readlink(dir + "/c"));
  }

  private static void rights(File dir) throws Exception {
    File f = new File(dir, "tool");
    check(f.createNewFile() && f.canRead() && f.canWrite() && !f.canExecute());
    check(f.setExecutable(true) && f.canExecute());
    same(0700, Os.stat(f.getPath()).st_mode & 0777);
    Os.chmod(f.getPath(), 0400);
    check(!f.canWrite());
    try { new FileOutputStream(f); throw new AssertionError("written"); } catch (FileNotFoundException expected) {}
    check(f.setWritable(true, false));
    same(0622, Os.stat(f.getPath()).st_mode & 0777);
    check(f.setReadOnly() && !f.canWrite() && f.delete());
    int before = Os.umask(022);
    same(077, before);
    Os.close(Os.open(f.getPath(), O_CREAT | O_WRONLY, 0666));
    same(0644, Os.stat(f.getPath()).st_mode & 0777);
    Os.umask(before);
    byte[] seed = new byte[32];
    try (DataInputStream random = new DataInputStream(new FileInputStream("/dev/urandom"))) { random.readFully(seed); }
    check(!Arrays.equals(seed, new byte[32]) && new File("/dev/null").exists());
    try (FileOutputStream none = new FileOutputStream("/dev/null")) { none.write(1); }
    File apk = new File("/system/framework");
    check(!apk.canWrite());
  }

  private static void process(Context context) throws Exception {
    same(android.os.Process.myPid(), Os.getpid());
    same(android.os.Process.myUid(), Os.geteuid());
    same(android.os.Process.myTid(), Os.gettid());
    Os.kill(Os.getpid(), 0);
    errno(EPERM, "kill failed: EPERM (Operation not permitted)", () -> Os.kill(1, SIGKILL));
    errno(EPERM, null, () -> Os.setuid(0));
    same(null, System.getenv("SYS_TEST"));
    Os.setenv("SYS_TEST", "one", true);
    Os.setenv("SYS_TEST", "two", false);
    same("one", System.getenv("SYS_TEST"));
    check(Arrays.asList(Os.environ()).contains("SYS_TEST=one") && System.getenv().containsKey("SYS_TEST"));
    Os.unsetenv("SYS_TEST");
    same(null, Os.getenv("SYS_TEST"));
    same("/data", Os.getenv("ANDROID_DATA"));
    same(4096L, Os.sysconf(_SC_PAGESIZE));
    same(100L, Os.sysconf(_SC_CLK_TCK));
    same((long) Runtime.getRuntime().availableProcessors(), Os.sysconf(_SC_NPROCESSORS_CONF));
    same(-1L, Os.sysconf(9999));
    same("Linux", Os.uname().sysname);
    same(9, SIGKILL);
    same("EAGAIN", OsConstants.errnoName(11));
    same("EAI_NODATA", OsConstants.gaiName(EAI_NODATA));
    same("Connection refused", Os.strerror(ECONNREFUSED));
    same("Aborted", Os.strsignal(SIGABRT));
    same("127.0.0.1", Os.inet_pton(AF_INET, "127.0.0.1").getHostAddress());
    same(null, Os.inet_pton(AF_INET, "example.org"));
    try { new ErrnoException("connect", ECONNREFUSED).rethrowAsIOException(); }
    catch (IOException e) {
      same("connect failed: ECONNREFUSED (Connection refused)", e.getMessage());
      check(e.getCause() instanceof ErrnoException);
    }
    same(StructTimeval.fromMillis(1500), StructTimeval.fromMillis(1500));
    same(1500L, StructTimeval.fromMillis(1500).toMillis());
    check(new StructTimespec(1, 2).compareTo(new StructTimespec(1, 3)) < 0);
  }
}
