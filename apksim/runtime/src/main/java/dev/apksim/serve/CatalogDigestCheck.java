package dev.apksim.serve;

import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.AccessDeniedException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.PosixFilePermission;
import java.nio.file.attribute.PosixFilePermissions;
import java.security.MessageDigest;
import java.security.MessageDigestSpi;
import java.security.NoSuchAlgorithmException;
import java.security.NoSuchProviderException;
import java.security.Provider;
import java.security.Security;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.List;
import java.util.Random;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.locks.LockSupport;
import java.util.function.BooleanSupplier;
import java.util.stream.Collectors;
import java.util.stream.Stream;

/**
 * Checks how serve and beam store an upload ({@link Catalog#upload}; scripts/check-upload-digest.sh, CI): the copy is
 * hashed while it is written, by a thread of its own that reads back what was written ({@code Catalog.TrailingDigest}),
 * and the file becomes {@code uploads/<sha256>.apk}, or is refused when beam's page named another SHA-256. Why: the
 * hash no longer sees the bytes the copy loop sees, so a slip in its bookkeeping (a buffer's tail, a lost wake-up)
 * names a file by the wrong hash or never ends, and a failed upload could leave its thread and part file behind.
 * Checked: the name is the SHA-256 of what was sent and the file holds it, for sizes around the 256 KB buffers, with a
 * length (nothing after it is read, a length of 0 included) and without, in reads of 1, 7 and mixed sizes; while a body
 * pauses the hash has caught up and waits rather than spins; a hash held at its first bytes until the copy has ended
 * reads the 1 MB more it wrote (the copy goes on meanwhile); a matching expected SHA-256 is stored, and one that is
 * another APK's, a digit off (the first or the last), a digit short or a digit long is refused naming the APK's, with
 * nothing stored or announced, and bytes stored already keep their file; the body's IOException, RuntimeException or
 * Error, a body shorter than its length, one over the limit (with a length: before a part file is made, the uploads
 * folder read-only meanwhile), a non-ZIP and a part file cut short under the hash (the refusal says so) each throw and
 * leave no incoming-*.part and no digest thread; the limit itself is allowed; the same bytes twice share one file; an
 * upload that hangs is reported. SHA-256 goes through a provider of the check's own, put first, that counts what
 * digest threads hash and can hold them.
 */
public final class CatalogDigestCheck {
  private static final String DIGEST_THREAD = "apksim-upload-digest";
  /** The catalog's limit (`--max-upload`). */
  private static final int MAX = 4 << 20;
  /** How long the digest thread may take to catch up, to wait, to end once its upload failed, or be held. */
  private static final long WAIT_NS = 2_000_000_000L;
  /** How long one upload may take before it counts as hung. */
  private static final long STEP_NS = 6_000_000_000L;
  /** Read sizes (each also no more than the reader asks for): as much as asked, 1 byte, 7 bytes, mixed. */
  private static final int[] ALL = {Integer.MAX_VALUE}, ONE = {1}, SEVEN = {7};
  private static final int[] MIXED = {1, 7, 4096, 65537, 3, (1 << 18) - 1, 1 << 18, 131071, (1 << 18) + 1, 13};
  private static final Random RANDOM = new Random(746);
  private static final List<Catalog.App> announced = new ArrayList<>();
  private static volatile Watch watch;
  /** What the check is at (the upload's description), for a failure of its own steps. */
  private static volatile String step = "setting up";
  private static Catalog catalog;
  private static int stored, refused;

  private CatalogDigestCheck() {}

  private record Watch(String what, long deadline) {}

  public static void main(String[] args) {
    try {
      check(Path.of(args[0]));
    } catch (Throwable t) {
      t.printStackTrace();
      fail(step + ": checking it threw " + t);
    }
    System.out.println("stored " + stored + " uploads by their SHA-256 and refused " + refused
        + " leaving nothing behind");
  }

  private static void check(Path state) throws Exception {
    countSha256();
    startWatchdog();
    catalog = new Catalog(List.of(), state, "beam", MAX);
    catalog.onReady = announced::add;

    // As fast as the body goes, around the copy's and the hash's 256 KB buffers: with a length (and bytes after it that
    // must stay unread, a keep-alive connection's next request) and without one (-1: to the end); some named by their
    // SHA-256 as beam's page does.
    for (int size : new int[] {4, (1 << 18) - 1, 1 << 18, (1 << 18) + 1, (3 << 20) + 7}) {
      stores("an upload of " + size + " bytes", apk(size), ALL, false, true, false);
      stores("an upload of " + size + " bytes with no length", apk(size), ALL, false, false, true);
    }
    stores("an upload of 4 bytes in reads of 1 byte", apk(4), ONE, false, true, false);
    stores("an upload of 4099 bytes in reads of 1 byte with no length", apk(4099), ONE, false, false, true);
    stores("an upload of 262145 bytes in reads of 7 bytes", apk((1 << 18) + 1), SEVEN, false, true, true);
    stores("an upload of 262145 bytes in reads of 7 bytes with no length", apk((1 << 18) + 1), SEVEN, false, false,
        false);
    stores("an upload of 3145735 bytes in reads of mixed sizes", apk((3 << 20) + 7), MIXED, false, true, false);
    stores("an upload of 3145735 bytes in reads of mixed sizes with no length", apk((3 << 20) + 7), MIXED, false, false,
        true);
    // A body that pauses before each read: by then the hash has read all that was written, and waits for more.
    stores("an upload of 1048579 bytes that pauses between reads", apk((1 << 20) + 3), MIXED, true, true, true);
    stores("an upload of 1048579 bytes that pauses between reads, with no length", apk((1 << 20) + 3), MIXED, true,
        false, false);
    behind();
    stores("an upload of exactly the limit with no length", apk(MAX), ALL, false, false, false);
    stores("an upload whose length is exactly the limit", apk(MAX), ALL, false, true, false);

    // The same bytes twice: one file, two ids.
    byte[] twice = apk((1 << 18) + 1);
    Catalog.App first = stores("an upload of bytes about to be sent again", twice, ALL, false, true, false);
    Catalog.App again = stores("the same bytes uploaded again", twice, MIXED, true, false, true);
    if (!again.path().equals(first.path()) || again.id().equals(first.id())) {
      fail("the same bytes uploaded again: not a new id for the same file");
    }
    stillThere("the same bytes uploaded again", first);

    // A SHA-256 named that is not the bytes': refused, saying what the bytes' is, however near it comes.
    byte[] other = apk((1 << 18) + 1);
    String sha = sha(other);
    wrongSha("an upload whose SHA-256 is not the one the page named", other, true, false, sha(apk(64)));
    wrongSha("an upload one hex digit off (its last) the SHA-256 the page named, paused, with no length", other, false,
        true, flip(sha, 63));
    wrongSha("an upload one hex digit off (its first) the SHA-256 the page named", other, true, false, flip(sha, 0));
    wrongSha("an upload whose SHA-256 the page named less its last hex digit", other, true, false,
        sha.substring(0, 63));
    wrongSha("an upload whose SHA-256 the page named with a hex digit more", other, false, false, sha + "0");
    // Bytes stored already, named by another SHA-256: refused before they are stored, so the file both ids share stays.
    wrongSha("the same bytes uploaded a third time, named by another SHA-256", twice, true, false, flip(sha(twice), 0));
    stillThere("the same bytes uploaded a third time, named by another SHA-256", first);

    // Failures: each throws and leaves nothing, the digest thread included (the paused bodies have it waiting).
    for (Throwable failure : new Throwable[] {new IOException("connection reset (the check's)"),
        new IllegalStateException("a bad chunk header (the check's)"), new CheckError()}) {
      String what = "an upload whose body throws " + failure.getClass().getSimpleName() + " after 300000 bytes";
      Throwable t = refuses(what, new Failing(what, apk(1 << 20), 300_000, failure), -1, null);
      if (t != failure) fail(what + ": threw " + t + ", not the body's own " + failure);
    }
    String what = "an upload whose body ends before its length";
    says(what, refuses(what, new Body(what, apk(300_000), MIXED, true), 300_001, null), "ended early");
    what = "an upload over the limit with no length";
    says(what, refuses(what, new Body(what, apk(MAX + 1), ALL, true), -1, null), "too large");
    overLimit();
    // A length of 0 reads nothing, though the body goes on (the next request: here an APK's bytes).
    what = "an empty upload (a length of 0) followed by an APK's bytes";
    says(what, refuses(what, new Body(what, apk(1000), ALL, false), 0, null), "not an APK");
    what = "an empty upload with no length";
    says(what, refuses(what, new Body(what, new byte[0], ALL, false), -1, null), "not an APK");
    byte[][] notZips = {{'P'}, {'P', 'K', 3}, magic('Q', 'K', 3, 4), magic('P', 'Q', 3, 4), magic('P', 'K', 5, 4),
        magic('P', 'K', 3, 6)};
    for (byte[] body : notZips) {
      what = "an upload of " + body.length + " bytes starting "
          + Arrays.toString(Arrays.copyOf(body, Math.min(4, body.length)));
      says(what, refuses(what, new Body(what, body, ALL, false), body.length, null), "not an APK");
    }
    cutShort();
  }

  /**
   * The hash held at its first 256 KB until the copy has written the rest and waits for the hash (in `finish`): it then
   * reads all the copy wrote, 1 MB more (4 of its buffers), though the copy has ended.
   */
  private static void behind() throws IOException {
    String what = "an upload whose hash is held at its first bytes until the copy has ended 1 MB later";
    byte[] apk = apk((1 << 20) + (1 << 18) + 5);
    Thread copier = Thread.currentThread();
    Body body = new Body(what, withTail(apk), ALL, false) {
      @Override
      void next(int handedOut) {
        if (turn == 1) heldAtStart(what);
      }
    };
    holding(what, () -> body.pos == apk.length && copier.getState() == Thread.State.WAITING,
        () -> stores(what, body, apk, apk.length, sha(apk)));
  }

  /** The part file cut short under the hash (as a read error would): the upload fails saying so, leaving nothing. */
  private static void cutShort() throws IOException {
    String what = "an upload whose part file is cut short before the hash has read all of it";
    byte[] apk = apk(200_000);
    CountDownLatch cut = new CountDownLatch(1);
    Body body = new Body(what, apk, new int[] {100_000}, false) {
      @Override
      void next(int handedOut) throws IOException {
        if (turn == 1) heldAtStart(what);
        if (turn != 2) return;
        // All written; the digest thread holds the first half and has the second still to read.
        List<Path> parts;
        try (Stream<Path> s = Files.list(catalog.uploadsDir())) {
          parts = s.filter(p -> p.getFileName().toString().startsWith("incoming-")).toList();
        }
        if (parts.size() != 1) fail(what + ": " + parts.size() + " incoming-* files, not the one being written");
        try (FileChannel ch = FileChannel.open(parts.get(0), StandardOpenOption.WRITE)) {
          ch.truncate(4);
        }
        cut.countDown();
      }
    };
    says(what, holding(what, () -> cut.getCount() == 0, () -> refuses(what, body, -1, null)),
        "shorter than what was written");
  }

  /**
   * A length over the limit: refused before its body is read or a part file is made. The uploads folder is read-only
   * meanwhile, so making one fails (as root it would not: then the body left unread and the folder unchanged hold).
   */
  private static void overLimit() throws IOException {
    String what = "an upload whose length is over the limit";
    Body over = new Body(what, apk(MAX + 1), ALL, false);
    Path uploads = catalog.uploadsDir();
    Set<PosixFilePermission> was = Files.getPosixFilePermissions(uploads);
    Files.setPosixFilePermissions(uploads, PosixFilePermissions.fromString("r-xr-xr-x"));
    Throwable t;
    try {
      t = refuses(what, over, MAX + 1, null);
    } finally {
      Files.setPosixFilePermissions(uploads, was);  // a failure above exits first: the script restores it then
    }
    if (t instanceof AccessDeniedException) {
      fail(what + ": a part file was made before the length was refused (" + t + ")");
    }
    says(what, t, "too large");
    if (over.touched) fail(what + ": its body was read, not refused before a part file was made");
  }

  /** Uploads `apk` with a length (and bytes after it) or without one; see the other `stores`. */
  private static Catalog.App stores(String what, byte[] apk, int[] sizes, boolean pause, boolean withLength,
      boolean expect) throws IOException {
    what += expect ? ", its SHA-256 named" : "";
    Body body = new Body(what, withLength ? withTail(apk) : apk, sizes, pause);
    return stores(what, body, apk, withLength ? apk.length : -1, expect ? sha(apk) : null);
  }

  /**
   * Uploads `body` and checks that `apk` was read from it and stored as the SHA-256 of its bytes with them as its
   * content, its id leads there, it was announced once, nothing else was left, and the digest thread has ended.
   */
  private static Catalog.App stores(String what, Body body, byte[] apk, long length, String expect) throws IOException {
    String sha = sha(apk);
    Path uploads = catalog.uploadsDir();
    TreeSet<String> expected = files(uploads);
    int told = announced.size();
    Catalog.App a = null;
    try {
      a = upload(what, body, length, expect);
    } catch (IOException | RuntimeException | Error e) {
      fail(what + " was refused: " + e);
    }
    if (body.pos != apk.length) fail(what + ": " + body.pos + " bytes of the body read, not its " + apk.length);
    Path want = uploads.resolve(sha + ".apk");
    if (!a.path().equals(want)) {
      fail(what + ": stored as " + a.path().getFileName() + ", but the SHA-256 of what was sent is " + sha);
    }
    if (!Files.isRegularFile(want, LinkOption.NOFOLLOW_LINKS)) fail(what + ": " + want.getFileName() + " is not there");
    if (!Arrays.equals(Files.readAllBytes(want), apk)) {
      fail(what + ": " + want.getFileName() + " does not hold what was sent");
    }
    expected.add(want.getFileName().toString());
    expected.add(a.id() + ".ref");
    folderIs(what, expected);
    Catalog.App found = catalog.find(a.id());
    if (found == null || !found.path().equals(want)) fail(what + ": its id does not lead to " + want.getFileName());
    if (announced.size() != told + 1 || !announced.get(told).id().equals(a.id())) {
      fail(what + ": not announced (onReady) once");
    }
    noDigestThread(what);
    stored++;
    return a;
  }

  /** `apk` uploaded naming `named`, which is not its SHA-256: refused, saying what its SHA-256 is (not the named). */
  private static void wrongSha(String what, byte[] apk, boolean withLength, boolean pause, String named)
      throws IOException {
    Body body = new Body(what, withLength ? withTail(apk) : apk, pause ? MIXED : ALL, pause);
    says(what, refuses(what, body, withLength ? apk.length : -1, named), "SHA-256 is " + sha(apk));
  }

  /** An earlier upload's id still leads to its file, and the file is there. */
  private static void stillThere(String what, Catalog.App a) throws IOException {
    Catalog.App found = catalog.find(a.id());
    if (found == null || !found.path().equals(a.path()) || !Files.isRegularFile(a.path())) {
      fail(what + ": the first id no longer leads to " + a.path().getFileName());
    }
  }

  /**
   * Uploads `body`, which must be refused: what it threw, once the uploads folder is as it was, nothing was announced,
   * nothing past the length was read and no digest thread is left.
   */
  private static Throwable refuses(String what, Body body, long length, String expect) throws IOException {
    TreeSet<String> before = files(catalog.uploadsDir());
    int told = announced.size();
    Throwable thrown = null;
    try {
      Catalog.App a = upload(what, body, length, expect);
      fail(what + " was stored as " + a.path().getFileName() + ", not refused");
    } catch (IOException | RuntimeException | Error e) {
      thrown = e;
    }
    folderIs(what, before);
    if (announced.size() != told) fail(what + ": announced (onReady) although refused");
    if (length >= 0 && body.pos > length) {
      fail(what + ": " + body.pos + " bytes of the body read, past its length " + length);
    }
    noDigestThread(what);
    refused++;
    return thrown;
  }

  private static Catalog.App upload(String what, Body body, long length, String expect) throws IOException {
    step = what;
    CountingSha256.hashed.set(0);
    CountingSha256.hasher = null;
    watch = new Watch(what, System.nanoTime() + STEP_NS);
    try {
      return catalog.upload(body, length, "check.apk", List.of(), expect);
    } finally {
      watch = null;
    }
  }

  private static void says(String what, Throwable t, String text) {
    if (!(t instanceof IOException) || t.getMessage() == null || !t.getMessage().contains(text)) {
      fail(what + ": refused with " + t + ", not an IOException saying " + text);
    }
  }

  private static void folderIs(String what, TreeSet<String> expected) throws IOException {
    TreeSet<String> now = files(catalog.uploadsDir());
    if (now.equals(expected)) return;
    TreeSet<String> extra = new TreeSet<>(now), missing = new TreeSet<>(expected);
    extra.removeAll(expected);
    missing.removeAll(now);
    fail(what + ": the uploads folder " + (extra.isEmpty() ? "" : "has " + extra + " left over")
        + (extra.isEmpty() || missing.isEmpty() ? "" : " and ") + (missing.isEmpty() ? "" : "lacks " + missing));
  }

  private static TreeSet<String> files(Path dir) throws IOException {
    try (Stream<Path> s = Files.list(dir)) {
      return s.map(p -> p.getFileName().toString()).collect(Collectors.toCollection(TreeSet::new));
    }
  }

  /**
   * Before a paused body hands out more: waits until the digest thread has hashed all `n` bytes written so far (the
   * hash runs beside the copy), then until it waits for more rather than spinning.
   */
  private static void caughtUp(String what, long n) {
    long end = System.nanoTime() + WAIT_NS;
    while (CountingSha256.hashed.get() < n) {
      if (System.nanoTime() - end > 0) {
        fail(what + ": not hashed while it was written: " + (CountingSha256.hasher == null
            ? "no thread named " + DIGEST_THREAD + " hashed any of it"
            : "its digest thread had hashed " + CountingSha256.hashed.get() + " of the " + n + " bytes written")
            + " 2 s into a pause");
      }
      LockSupport.parkNanos(100_000);
    }
    if (CountingSha256.hashed.get() > n) {
      fail(what + ": its digest thread hashed " + CountingSha256.hashed.get() + " bytes of the " + n + " written");
    }
    Thread hasher = CountingSha256.hasher;
    end = System.nanoTime() + WAIT_NS;
    for (Thread.State s; (s = hasher.getState()) != Thread.State.WAITING && s != Thread.State.TIMED_WAITING; ) {
      if (System.nanoTime() - end > 0) {
        fail(what + ": its digest thread, all written hashed, does not wait for more (" + s + " for 2 s)");
      }
      LockSupport.parkNanos(100_000);
    }
  }

  /** Within 2 s no thread named apksim-upload-digest is alive: a stored upload joined it, a refused one let it go. */
  private static void noDigestThread(String what) {
    long end = System.nanoTime() + WAIT_NS;
    while (digestThreadAlive()) {
      if (System.nanoTime() - end > 0) {
        fail(what + ": a thread named " + DIGEST_THREAD + " is still alive 2 s after (not abandoned)");
      }
      LockSupport.parkNanos(1_000_000);
    }
  }

  private static boolean digestThreadAlive() {
    for (Thread t : Thread.getAllStackTraces().keySet()) {
      if (t.isAlive() && t.getName().equals(DIGEST_THREAD)) return true;
    }
    return false;
  }

  private static void waitFor(CountDownLatch latch, String failure) {
    try {
      if (!latch.await(WAIT_NS, TimeUnit.NANOSECONDS)) fail(failure + " within 2 s");
    } catch (InterruptedException e) {
      fail(failure + " (interrupted)");
    }
  }

  /** Before the body's second read: the digest thread is held at its first update (the first read's bytes). */
  private static void heldAtStart(String what) {
    waitFor(CountingSha256.held, what + ": no thread named " + DIGEST_THREAD + " started hashing it");
  }

  private interface Upload<T> {
    T run() throws IOException;
  }

  /**
   * Runs `upload` with the digest thread held at its first update until `until` holds, and checks that the copy went on
   * meanwhile: a hold that ran out its 2 s means the copy was waiting for the hash.
   */
  private static <T> T holding(String what, BooleanSupplier until, Upload<T> upload) throws IOException {
    CountingSha256.heldTooLong = false;
    CountingSha256.held = new CountDownLatch(1);
    CountingSha256.holdUntil = until;
    T r;
    try {
      r = upload.run();
    } finally {
      CountingSha256.holdUntil = null;
    }
    if (CountingSha256.heldTooLong) {
      fail(what + ": the copy did not go on while the hash was held (it waits for the hash)");
    }
    return r;
  }

  /** An upload that never ends (a hash that never catches up, say) is reported rather than waited on. */
  private static void startWatchdog() {
    Thread t = new Thread(() -> {
      while (true) {
        LockSupport.parkNanos(50_000_000L);
        Watch w = watch;
        if (w != null && System.nanoTime() - w.deadline() > 0) {
          fail(w.what() + ": did not end within " + STEP_NS / 1_000_000_000L + " s (its hash never finished?)");
        }
      }
    }, "apksim-check-watchdog");
    t.setDaemon(true);
    t.start();
  }

  /** Puts {@link CountingSha256} first, so the catalog's digest threads hash through it. */
  private static void countSha256() throws NoSuchAlgorithmException {
    Provider p = new Provider("CatalogDigestCheck", "1", "SHA-256 that counts what upload digest threads hash") {
      {
        putService(new Service(this, "MessageDigest", "SHA-256", CountingSha256.class.getName(), null, null) {
          @Override
          public Object newInstance(Object parameter) throws NoSuchAlgorithmException {
            try {
              return new CountingSha256();
            } catch (NoSuchProviderException e) {
              throw new NoSuchAlgorithmException(e);
            }
          }
        });
      }
    };
    Security.insertProviderAt(p, 1);
    if (MessageDigest.getInstance("SHA-256").getProvider() != p) {
      fail("the check's counting SHA-256 is not the one MessageDigest gives");
    }
  }

  /**
   * SHA-256 from the JDK's SUN provider, counting what threads named apksim-upload-digest give it; it can hold them.
   */
  public static final class CountingSha256 extends MessageDigestSpi {
    /** Bytes hashed on digest threads since the current upload began, and the last such thread. */
    static final AtomicLong hashed = new AtomicLong();
    static volatile Thread hasher;
    /** While `holdUntil` is set, a digest thread's update counts `held` down and waits until it holds (2 s at most). */
    static volatile CountDownLatch held;
    static volatile BooleanSupplier holdUntil;
    /** A digest thread was let go by that bound, not by the check (then for good). */
    static volatile boolean heldTooLong;
    private final MessageDigest real;

    public CountingSha256() throws NoSuchAlgorithmException, NoSuchProviderException {
      real = MessageDigest.getInstance("SHA-256", "SUN");
    }

    private static boolean onDigestThread() {
      return Thread.currentThread().getName().equals(DIGEST_THREAD);
    }

    private static void before() {
      BooleanSupplier until = holdUntil;
      if (until == null || !onDigestThread()) return;
      held.countDown();
      long end = System.nanoTime() + WAIT_NS;
      while (!until.getAsBoolean()) {
        if (System.nanoTime() - end > 0) {
          heldTooLong = true;
          holdUntil = null;
          return;
        }
        LockSupport.parkNanos(100_000);
      }
    }

    private static void after(long n) {
      if (!onDigestThread()) return;
      hasher = Thread.currentThread();
      hashed.addAndGet(n);
    }

    @Override
    protected void engineUpdate(byte b) {
      before();
      real.update(b);
      after(1);
    }

    @Override
    protected void engineUpdate(byte[] b, int off, int len) {
      before();
      real.update(b, off, len);
      after(len);
    }

    @Override
    protected void engineUpdate(ByteBuffer in) {
      before();
      int n = in.remaining();
      real.update(in);
      after(n);
    }

    @Override
    protected byte[] engineDigest() {
      return real.digest();
    }

    @Override
    protected void engineReset() {
      real.reset();
    }

    @Override
    protected int engineGetDigestLength() {
      return 32;
    }
  }

  /**
   * A request body: `data` handed out in reads of `sizes` in turn, each no more than asked. `pause`: before each read
   * after the first, the digest thread has caught up ({@link CatalogDigestCheck#caughtUp}).
   */
  private static class Body extends InputStream {
    final String what;
    final byte[] data;
    final int[] sizes;
    final boolean pause;
    /** Bytes handed out (read by a held digest thread too). */
    volatile int pos;
    int turn;
    boolean touched;

    Body(String what, byte[] data, int[] sizes, boolean pause) {
      this.what = what;
      this.data = data;
      this.sizes = sizes;
      this.pause = pause;
    }

    @Override
    public int read() throws IOException {
      byte[] one = new byte[1];
      return read(one, 0, 1) < 0 ? -1 : one[0] & 0xff;
    }

    @Override
    public int read(byte[] b, int off, int len) throws IOException {
      touched = true;
      if (len == 0) return 0;
      if (pause && pos > 0) caughtUp(what, pos);
      next(pos);
      if (pos >= data.length) return -1;
      int n = Math.min(len, Math.min(sizes[turn++ % sizes.length], data.length - pos));
      System.arraycopy(data, pos, b, off, n);
      pos += n;
      return n;
    }

    /** Before each read, with the bytes handed out so far (in `turn` reads): where a body fails or acts. */
    void next(int handedOut) throws IOException {}
  }

  /** A paused body that throws `failure` once `at` bytes are handed out (the digest thread then waits for more). */
  private static final class Failing extends Body {
    private final int at;
    private final Throwable failure;

    Failing(String what, byte[] data, int at, Throwable failure) {
      super(what, data, MIXED, true);
      this.at = at;
      this.failure = failure;
    }

    @Override
    void next(int handedOut) throws IOException {
      if (handedOut < at) return;
      if (failure instanceof IOException e) throw e;
      if (failure instanceof RuntimeException e) throw e;
      throw (Error) failure;
    }
  }

  private static final class CheckError extends Error {
    CheckError() {
      super("the check's own Error");
    }
  }

  /** Random bytes that start as a ZIP does (PK\3\4), or as much of that as fits. */
  private static byte[] apk(int size) {
    byte[] b = new byte[size];
    RANDOM.nextBytes(b);
    System.arraycopy(new byte[] {'P', 'K', 3, 4}, 0, b, 0, Math.min(4, size));
    return b;
  }

  /** 1000 random bytes that start with these four. */
  private static byte[] magic(int a, int b, int c, int d) {
    byte[] r = apk(1000);
    r[0] = (byte) a;
    r[1] = (byte) b;
    r[2] = (byte) c;
    r[3] = (byte) d;
    return r;
  }

  /** `apk` and then 1000 bytes more: a body that goes on past the upload's length. */
  private static byte[] withTail(byte[] apk) {
    byte[] r = Arrays.copyOf(apk, apk.length + 1000);
    byte[] tail = new byte[1000];
    RANDOM.nextBytes(tail);
    System.arraycopy(tail, 0, r, apk.length, 1000);
    return r;
  }

  /** `hex` with its digit at `i` changed. */
  private static String flip(String hex, int i) {
    return hex.substring(0, i) + (hex.charAt(i) == '0' ? '1' : '0') + hex.substring(i + 1);
  }

  private static String sha(byte[] b) {
    try {
      return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256", "SUN").digest(b));
    } catch (NoSuchAlgorithmException | NoSuchProviderException e) {
      throw new IllegalStateException(e);
    }
  }

  private static void fail(String why) {
    System.err.println("FAIL: " + why);
    System.exit(1);
  }
}
