package fixture;

import static fixture.Check.*;

import android.content.Context;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.io.*;
import java.lang.ref.*;
import java.math.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.text.*;
import java.time.*;
import java.time.format.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.concurrent.locks.*;
import java.util.function.*;
import java.util.regex.*;
import java.util.stream.*;
import java.util.zip.*;
import javax.crypto.*;
import javax.crypto.spec.*;

/** Library corners that apps and their libraries lean on. Every part runs, so one run names every gap. */
public final class More {
  public static void run(Context context) throws Exception {
    AssertionError all = new AssertionError("parts failed");
    List<String> failed = new ArrayList<>();
    Map<String, Check.Work> parts = new LinkedHashMap<>();
    parts.put("serialization", More::serialization);
    parts.put("customSerialization", More::customSerialization);
    parts.put("keyStoreSecret", More::keyStoreSecret);
    parts.put("keyStorePair", More::keyStorePair);
    parts.put("time", More::time);
    parts.put("zones", More::zones);
    parts.put("regex", More::regex);
    parts.put("numbers", More::numbers);
    parts.put("newer", More::newer);
    parts.put("pools", More::pools);
    parts.put("locks", More::locks);
    parts.put("timers", More::timers);
    parts.put("references", More::references);
    parts.put("bundles", More::bundles);
    parts.put("zip", More::zip);
    parts.put("ciphers", More::ciphers);
    parts.put("streams", More::streams);
    parts.put("texts", More::texts);
    parts.put("collections", More::collections);
    parts.put("http", More::http);
    parts.put("processes", More::processes);
    parts.put("interrupts", More::interrupts);
    for (Map.Entry<String, Check.Work> part : parts.entrySet()) {
      try { part.getValue().run(); }
      catch (Throwable t) { failed.add(part.getKey()); all.addSuppressed(new RuntimeException(part.getKey(), t)); }
    }
    if (!failed.isEmpty()) throw new AssertionError(failed.toString(), all.getSuppressed()[0].getCause()) {
      @Override public String toString() {
        StringBuilder s = new StringBuilder(super.toString());
        for (Throwable t : all.getSuppressed()) {
          s.append("\n * ").append(t.getMessage()).append(": ").append(t.getCause());
          StackTraceElement[] at = t.getCause().getStackTrace();
          for (int i = 0; i < Math.min(5, at.length); i++) s.append("\n     ").append(at[i]);
          if (t.getCause().getCause() != null) s.append("\n   caused by ").append(t.getCause().getCause());
        }
        return s.toString();
      }
    };
  }

  enum Kind { SMALL, LARGE { @Override int size() { return 9; } }; int size() { return 1; } }
  static class Base implements Serializable {
    private static final long serialVersionUID = 7;
    protected int id;
    String name;
    Base(int id, String name) { this.id = id; this.name = name; }
  }
  static final class Item extends Base {
    private static final long serialVersionUID = 1;
    private final List<Item> children = new ArrayList<>();
    private transient Object cache = "warm";
    private Kind kind = Kind.LARGE;
    private double[] weights = {1.5, -2};
    private Item self;
    private Map<String, Kind> byName = new HashMap<>();
    private long big = 1L << 40; private char c = 'x'; private boolean on = true; private float f = 2.5f; private byte b = -3; private short sh = 9;
    Item(int id, String name) { super(id, name); byName.put("k", Kind.SMALL); }
  }
  static byte[] write(Object... values) throws IOException {
    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    try (ObjectOutputStream out = new ObjectOutputStream(bytes)) { for (Object v : values) out.writeObject(v); }
    return bytes.toByteArray();
  }
  static Object read(byte[] bytes) throws Exception { try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes))) { return in.readObject(); } }

  private static void serialization() throws Exception {
    Item root = new Item(3, "root");
    root.children.add(new Item(4, "child"));
    root.self = root;
    Item back = (Item) read(write(root));
    yes(back != root && back.self == back, "the graph");
    same(3, back.id);
    same("root", back.name);
    same("child", back.children.get(0).name);
    same(null, back.cache);
    yes(back.kind == Kind.LARGE && back.byName.get("k") == Kind.SMALL, "enums stay themselves");
    same(new double[]{1.5, -2}, back.weights);
    yes(back.big == 1L << 40 && back.c == 'x' && back.on && back.f == 2.5f && back.b == -3 && back.sh == 9, "primitives");
    same(Arrays.asList(1, "two", null), read(write(Arrays.asList(1, "two", null))));
    same(new Object[]{"a", 1L}, read(write((Object) new Object[]{"a", 1L})));
    Item[] items = (Item[]) read(write((Object) new Item[]{root}));
    same("root", items[0].name);
    yes(read(write(Item.class)) == Item.class, "a class");
    NotSerializableException none = fails(NotSerializableException.class, () -> write(new Object[]{new More()}));
    same("fixture.More", none.getMessage());
  }

  static class Plain { int seed; Plain() { seed = 5; } }
  static final class Custom extends Plain implements Serializable {
    int a = 1; transient String extra = "e";
    private void writeObject(ObjectOutputStream out) throws IOException { out.defaultWriteObject(); out.writeUTF(extra + "!"); out.writeInt(12); }
    private void readObject(ObjectInputStream in) throws IOException, ClassNotFoundException { in.defaultReadObject(); extra = in.readUTF() + in.readInt(); }
  }
  static final class Single implements Serializable {
    static final Single ONE = new Single();
    private Object readResolve() { return ONE; }
  }
  static final class Swapped implements Serializable {
    private Object writeReplace() { return new Form("swapped"); }
  }
  static final class Form implements Serializable {
    final String text;
    Form(String text) { this.text = text; }
    private Object readResolve() { return text.toUpperCase(Locale.ROOT); }
  }
  public static final class External implements Externalizable {
    int value;
    public External() {}
    @Override public void writeExternal(ObjectOutput out) throws IOException { out.writeInt(value); }
    @Override public void readExternal(ObjectInput in) throws IOException { value = in.readInt() + 1; }
  }
  static final class Failure extends RuntimeException {
    final int code;
    Failure(String m, int code) { super(m); this.code = code; }
  }
  private static void customSerialization() throws Exception {
    Custom custom = new Custom();
    custom.a = 8;
    custom.seed = 99;
    Custom back = (Custom) read(write(custom));
    same("8 5 e!12", back.a + " " + back.seed + " " + back.extra);
    yes(read(write(Single.ONE)) == Single.ONE, "resolved");
    same("SWAPPED", read(write(new Swapped())));
    External e = new External();
    e.value = 4;
    same(5, ((External) read(write(e))).value);
    Failure f = (Failure) read(write(new Failure("lost", 3)));
    same("lost 3", f.getMessage() + " " + f.code);
    Supplier<String> lazy = (Supplier<String> & Serializable) () -> "x";
    same("x", lazy.get());
    ObjectStreamClass type = ObjectStreamClass.lookup(Item.class);
    same("fixture.More$Item", type.getName());
    same(1L, type.getSerialVersionUID());
  }

  private static void keyStoreSecret() throws Exception {
    KeyGenerator g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
    g.init(new KeyGenParameterSpec.Builder("secret", KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build());
    SecretKey key = g.generateKey();
    same(null, key.getEncoded());
    KeyStore store = KeyStore.getInstance("AndroidKeyStore");
    store.load(null);
    yes(store.containsAlias("secret") && store.isKeyEntry("secret"), "stored");
    Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
    c.init(Cipher.ENCRYPT_MODE, key);
    byte[] iv = c.getIV(), sealed = c.doFinal("hello".getBytes());
    same(12, iv.length);
    SecretKey again = ((KeyStore.SecretKeyEntry) store.getEntry("secret", null)).getSecretKey();
    c.init(Cipher.DECRYPT_MODE, again, new GCMParameterSpec(128, iv));
    same("hello", new String(c.doFinal(sealed)));
    yes(store.getKey("secret", null) != null && store.size() >= 1, "listed");
    store.deleteEntry("secret");
    yes(!store.containsAlias("secret") && store.getKey("secret", null) == null, "deleted");
    KeyGenerator mac = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore");
    mac.init(new KeyGenParameterSpec.Builder("mac", KeyProperties.PURPOSE_SIGN).build());
    Mac m = Mac.getInstance("HmacSHA256");
    m.init(mac.generateKey());
    same(32, m.doFinal(new byte[3]).length);
  }

  private static void keyStorePair() throws Exception {
    KeyPairGenerator g = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore");
    g.initialize(new KeyGenParameterSpec.Builder("ec", KeyProperties.PURPOSE_SIGN | KeyProperties.PURPOSE_VERIFY)
        .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1")).setDigests(KeyProperties.DIGEST_SHA256).build());
    KeyPair pair = g.generateKeyPair();
    KeyStore store = KeyStore.getInstance("AndroidKeyStore");
    store.load(null);
    Signature s = Signature.getInstance("SHA256withECDSA");
    s.initSign((PrivateKey) store.getKey("ec", null));
    s.update("data".getBytes());
    byte[] signature = s.sign();
    s.initVerify(store.getCertificate("ec").getPublicKey());
    s.update("data".getBytes());
    yes(s.verify(signature), "verified with the stored certificate");
    same(pair.getPublic(), store.getCertificate("ec").getPublicKey());
    KeyStore.PrivateKeyEntry entry = (KeyStore.PrivateKeyEntry) store.getEntry("ec", null);
    same(1, entry.getCertificateChain().length);
    KeyPairGenerator rsa = KeyPairGenerator.getInstance("RSA", "AndroidKeyStore");
    rsa.initialize(new KeyGenParameterSpec.Builder("rsa", KeyProperties.PURPOSE_DECRYPT | KeyProperties.PURPOSE_ENCRYPT)
        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_PKCS1).setKeySize(2048).build());
    KeyPair keys = rsa.generateKeyPair();
    Cipher c = Cipher.getInstance("RSA/ECB/PKCS1Padding");
    c.init(Cipher.ENCRYPT_MODE, keys.getPublic());
    byte[] sealed = c.doFinal(new byte[]{1, 2, 3});
    c.init(Cipher.DECRYPT_MODE, keys.getPrivate());
    same(new byte[]{1, 2, 3}, c.doFinal(sealed));
  }

  private static void time() throws Exception {
    LocalDateTime at = LocalDateTime.of(2024, 2, 29, 13, 5, 9);
    same("2024-02-29T13:05:09", at.toString());
    same("Thu, Feb 29 2024 01:05 PM", at.format(DateTimeFormatter.ofPattern("EEE, MMM d yyyy hh:mm a", Locale.US)));
    same("February 29, 2024", at.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(Locale.US)));
    same(LocalDate.of(2025, 2, 28), at.toLocalDate().plusYears(1));
    same("PT49H", java.time.Duration.between(at, at.plusHours(49)).toString());
    same(1709211909000L, at.toInstant(ZoneOffset.UTC).toEpochMilli());
    fails(DateTimeParseException.class, () -> LocalDate.parse("nope"));
    same("2024-02-29T14:05:09+01:00[Europe/Paris]", at.atZone(ZoneOffset.UTC).withZoneSameInstant(ZoneId.of("Europe/Paris")).toString());
    SimpleDateFormat f = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSSZ", Locale.US);
    f.setTimeZone(TimeZone.getTimeZone("UTC"));
    same("1970-01-01T00:00:00.000+0000", f.format(new Date(0)));
    same(5L, f.parse("1970-01-01T00:00:00.005+0000").getTime());
    fails(ParseException.class, () -> f.parse("x"));
    Calendar c = new GregorianCalendar(2024, Calendar.JANUARY, 31);
    c.add(Calendar.MONTH, 1);
    same(29, c.get(Calendar.DAY_OF_MONTH));
    same("1:05 PM", new SimpleDateFormat("h:mm a", Locale.US).format(new GregorianCalendar(2024, 0, 1, 13, 5).getTime()));
    same("1:05:09 PM", DateFormat.getTimeInstance(DateFormat.MEDIUM, Locale.US).format(new GregorianCalendar(2024, 0, 1, 13, 5, 9).getTime()).replace('\u202f', ' '));
    Clock fixed = new Clock() {
      @Override public ZoneId getZone() { return ZoneOffset.UTC; }
      @Override public Clock withZone(ZoneId z) { return this; }
      @Override public Instant instant() { return Instant.EPOCH; }
    };
    same("1970-01-01", LocalDate.now(fixed).toString());
  }

  private static void zones() {
    TimeZone before = TimeZone.getDefault();
    same(before.getID(), ZoneId.systemDefault().getId());
    TimeZone.setDefault(TimeZone.getTimeZone("Asia/Tokyo"));
    try {
      same("Asia/Tokyo", ZoneId.systemDefault().getId());
      same(9, new GregorianCalendar().getTimeZone().getRawOffset() / 3600000);
      same("09:00", new SimpleDateFormat("HH:mm", Locale.US).format(new Date(0)));
    } finally { TimeZone.setDefault(before); }
  }

  private static void regex() {
    Matcher m = Pattern.compile("(?<key>\\w+)=(?<value>[^;]*);?").matcher("a=1;b=two");
    StringBuilder all = new StringBuilder();
    while (m.find()) all.append(m.group("key")).append(m.group("value")).append(m.start("value"));
    same("a12btwo6", all.toString());
    // ICU accepts these, and the JDK does not.
    yes(Pattern.compile("\\{a}").matcher("{a}").matches(), "a closing brace");
    yes(Pattern.compile("[\\p{Lu}&&[^A]]+").matcher("BC").matches(), "an intersection");
    yes(Pattern.matches("\\p{IsAlphabetic}+", "\u00e9a") && Pattern.matches("\\p{Alpha}+", "ab"), "classes");
    yes(Pattern.compile("\\p{script=Latin}").matcher("a").matches(), "a script");
    // \w, \d and \b follow Unicode on Android.
    yes(Pattern.matches("\\w+", "\u00e9t\u00e9") && Pattern.matches("\\d", "\u0663"), "Unicode classes");
    same("X-X", "\u00e9-b".replaceAll("\\w", "X"));
    same("b$1", "a".replaceAll("a", Matcher.quoteReplacement("b$1")));
    same(Arrays.asList("a", "b", "", "c"), Arrays.asList("a,b,,c,,".split(",")));
    same("[1, 2]", Pattern.compile("\\d").matcher("1a2").results().map(MatchResult::group).collect(Collectors.toList()).toString());
    PatternSyntaxException bad = fails(PatternSyntaxException.class, () -> Pattern.compile("(a"));
    same("(a", bad.getPattern());
    same("\u0130".toLowerCase(Locale.ROOT).length(), 2);
  }

  private static void numbers() throws Exception {
    same("1,234.50", String.format(Locale.US, "%,.2f", 1234.5));
    same("0x00ff|  7|7  |true|%", String.format("0x%04x|%3d|%-3d|%b|%%", 255, 7, 7, true));
    same("$1,234.50", NumberFormat.getCurrencyInstance(Locale.US).format(1234.5));
    same("12%", NumberFormat.getPercentInstance(Locale.US).format(0.12));
    same("1.234,5", NumberFormat.getInstance(Locale.GERMANY).format(1234.5));
    same("1 234.50", new DecimalFormat("#,##0.00", symbols()).format(1234.5));
    same(1234.5, NumberFormat.getInstance(Locale.US).parse("1,234.5").doubleValue());
    same("0.33", BigDecimal.ONE.divide(new BigDecimal(3), 2, RoundingMode.HALF_UP).toPlainString());
    same(new BigInteger("1267650600228229401496703205376"), BigInteger.ONE.shiftLeft(100));
    same("1.0E10", String.valueOf(1e10));
    same(Integer.MAX_VALUE, (int) 1e20);
    same(-1, Integer.compareUnsigned(1, -1));
    fails(NumberFormatException.class, () -> Integer.parseInt("1x"));
    fails(ArithmeticException.class, () -> Math.addExact(Integer.MAX_VALUE, 1));
    same("USD", Currency.getInstance(Locale.US).getCurrencyCode());
    Random random = new Random(42) { @Override protected int next(int bits) { return super.next(bits) & 3; } };
    yes(random.nextInt() <= 3, "an own generator");
    same(-1170105035, new Random(42).nextInt());
    yes(SecureRandom.getInstance("SHA1PRNG").nextInt(5) < 5, "secure random");
    same(36, UUID.randomUUID().toString().length());
  }
  private static DecimalFormatSymbols symbols() { DecimalFormatSymbols s = new DecimalFormatSymbols(Locale.US); s.setGroupingSeparator(' '); return s; }

  private static void newer() throws Exception {
    same("[1, 2]", List.of(1, 2).toString());
    fails(UnsupportedOperationException.class, () -> List.of(1).add(2));
    same(1, Map.of("a", 1).get("a"));
    same("ababab", "ab".repeat(3));
    same("x", " x ".strip());
    yes(" ".isBlank(), "blank");
    same(2L, "a\nb".lines().count());
    same("a", Optional.of("a").or(() -> Optional.of("b")).get());
    same(Arrays.asList(1, 2), Stream.of(1, 2, 3).takeWhile(i -> i < 3).collect(Collectors.toUnmodifiableList()));
    same("ok", CompletableFuture.supplyAsync(() -> "ok").orTimeout(5, TimeUnit.SECONDS).get());
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    new ByteArrayInputStream(new byte[]{1, 2}).transferTo(out);
    same(new byte[]{1, 2}, out.toByteArray());
    // Compiled against a newer SDK, Kotlin's own calls land on these (Android 15 and later have them).
    List<Object> list = new ArrayList<>(Arrays.asList("a", "b", "c"));
    for (String name : new String[]{"getFirst", "getLast", "removeFirst", "removeLast"}) all(list, name);
    same("[b]", list.toString());
    same(5, ofJava21(Math.class, "clamp", new Class<?>[]{long.class, int.class, int.class}, 9L, 1, 5));
    same(1.5f, ofJava21(Math.class, "clamp", new Class<?>[]{float.class, float.class, float.class}, 1f, 1.5f, 5f));
    same(Locale.US, ofJava21(Locale.class, "of", new Class<?>[]{String.class, String.class}, "en", "US"));
    same("[c, a]", List.class.getMethod("reversed").invoke(new ArrayList<>(Arrays.asList("a", "c"))).toString());
  }
  static <T> Object ofJava21(Class<T> owner, String name, Class<?>[] types, Object... args) throws Exception { return owner.getMethod(name, types).invoke(null, args); }
  private static void all(List<Object> list, String name) throws Exception {
    same(name.endsWith("First") ? "a" : "c", List.class.getMethod(name).invoke(list));
  }

  static final class Sum extends RecursiveTask<Long> {
    final int from, to;
    Sum(int from, int to) { this.from = from; this.to = to; }
    @Override protected Long compute() {
      if (to - from < 50) { long s = 0; for (int i = from; i < to; i++) s += i; return s; }
      Sum left = new Sum(from, (from + to) / 2), right = new Sum((from + to) / 2, to);
      left.fork();
      return right.compute() + left.join();
    }
  }
  private static void pools() throws Exception {
    same(499500L, new ForkJoinPool(3).invoke(new Sum(0, 1000)));
    same(499500L, new Sum(0, 1000).invoke());
    AtomicInteger before = new AtomicInteger(), after = new AtomicInteger();
    ThreadPoolExecutor pool = new ThreadPoolExecutor(1, 1, 1, TimeUnit.SECONDS, new LinkedBlockingQueue<>(), r -> { Thread t = new Thread(r, "own"); t.setDaemon(true); return t; }) {
      @Override protected void beforeExecute(Thread t, Runnable r) { before.incrementAndGet(); }
      @Override protected void afterExecute(Runnable r, Throwable t) { after.incrementAndGet(); }
    };
    same("own", pool.submit(() -> Thread.currentThread().getName()).get());
    ExecutionException e = fails(ExecutionException.class, () -> pool.submit((Callable<Object>) () -> { throw new IOException("inside"); }).get());
    same("inside", e.getCause().getMessage());
    pool.shutdown();
    yes(pool.awaitTermination(5, TimeUnit.SECONDS), "ended");
    same("2 2", before + " " + after);
    fails(RejectedExecutionException.class, () -> pool.execute(() -> {}));
    FutureTask<Integer> task = new FutureTask<Integer>(() -> 4) { @Override protected void done() { after.addAndGet(10); } };
    task.run();
    same(4, task.get());
    same(12, after.get());
    ScheduledExecutorService later = Executors.newScheduledThreadPool(1);
    CountDownLatch three = new CountDownLatch(3);
    ScheduledFuture<?> repeat = later.scheduleAtFixedRate(three::countDown, 0, 5, TimeUnit.MILLISECONDS);
    yes(three.await(5, TimeUnit.SECONDS) && repeat.cancel(false), "repeated");
    later.shutdownNow();
    same(Arrays.asList(1, 2), Executors.newCachedThreadPool().invokeAll(Arrays.<Callable<Integer>>asList(() -> 1, () -> 2)).stream().map(f -> { try { return f.get(); } catch (Exception x) { throw new IllegalStateException(x); } }).collect(Collectors.toList()));
    same("a+b", CompletableFuture.supplyAsync(() -> "a").thenCombine(CompletableFuture.supplyAsync(() -> "b"), (a, b) -> a + "+" + b).get());
    CompletionException failed = fails(CompletionException.class, () -> CompletableFuture.runAsync(() -> { throw new IllegalStateException("late"); }).join());
    same("late", failed.getCause().getMessage());
  }

  static final class Gate extends AbstractQueuedSynchronizer {
    @Override protected int tryAcquireShared(int ignored) { return getState() == 1 ? 1 : -1; }
    @Override protected boolean tryReleaseShared(int ignored) { setState(1); return true; }
  }
  private static void locks() throws Exception {
    Gate gate = new Gate();
    AtomicReference<String> seen = new AtomicReference<>();
    Thread t = new Thread(() -> { gate.acquireShared(1); seen.set("through"); });
    t.start();
    gate.releaseShared(1);
    t.join(5000);
    same("through", seen.get());
    ReentrantLock lock = new ReentrantLock();
    Condition ready = lock.newCondition();
    boolean[] done = {false};
    Thread waiter = new Thread(() -> { lock.lock(); try { while (!done[0]) ready.awaitUninterruptibly(); seen.set("signalled"); } finally { lock.unlock(); } });
    waiter.start();
    lock.lock();
    try { done[0] = true; ready.signalAll(); } finally { lock.unlock(); }
    waiter.join(5000);
    same("signalled", seen.get());
    ReentrantReadWriteLock rw = new ReentrantReadWriteLock();
    rw.readLock().lock();
    yes(!rw.writeLock().tryLock(), "held");
    rw.readLock().unlock();
    StampedLock stamped = new StampedLock();
    yes(stamped.validate(stamped.tryOptimisticRead()), "optimistic");
    Exchanger<String> exchange = new Exchanger<>();
    Thread other = new Thread(() -> { try { seen.set(exchange.exchange("theirs")); } catch (InterruptedException x) { throw new IllegalStateException(x); } });
    other.start();
    same("theirs", exchange.exchange("mine", 5, TimeUnit.SECONDS));
    other.join(5000);
    same("mine", seen.get());
    CyclicBarrier barrier = new CyclicBarrier(1, () -> seen.set("tripped"));
    barrier.await();
    same("tripped", seen.get());
    Object monitor = new Object();
    fails(IllegalMonitorStateException.class, monitor::notify);
  }

  private static void timers() throws Exception {
    CountDownLatch twice = new CountDownLatch(2);
    java.util.Timer timer = new java.util.Timer("ticks", true);
    timer.schedule(new TimerTask() { @Override public void run() { twice.countDown(); if (twice.getCount() == 0) cancel(); } }, 1, 2);
    yes(twice.await(5, TimeUnit.SECONDS), "ticked");
    timer.cancel();
    fails(IllegalStateException.class, () -> timer.schedule(new TimerTask() { @Override public void run() {} }, 1));
    ThreadLocal<int[]> local = ThreadLocal.withInitial(() -> new int[]{7});
    local.get()[0]++;
    int[] other = {0};
    Thread t = new Thread(() -> other[0] = local.get()[0]);
    t.start();
    t.join();
    same("8 7", local.get()[0] + " " + other[0]);
  }

  static final class Key extends WeakReference<Object> {
    final int id;
    Key(Object o, int id, ReferenceQueue<Object> q) { super(o, q); this.id = id; }
  }
  private static void references() throws Exception {
    ReferenceQueue<Object> queue = new ReferenceQueue<>();
    Object[] held = {new Item(1, "gone")};
    Key key = new Key(held[0], 5, queue);
    yes(key.get() == held[0], "reachable");
    WeakHashMap<Object, String> map = new WeakHashMap<>();
    map.put(held[0], "v");
    held[0] = null;
    Reference<?> cleared = null;
    for (int i = 0; i < 100 && cleared == null; i++) { System.gc(); cleared = queue.remove(20); }
    yes(cleared == key && ((Key) cleared).id == 5 && key.get() == null, "queued as itself");
    same(0, map.size());
    Object token = new Object();
    same(token, new SoftReference<>(token).get());
    same(null, new PhantomReference<>(token, queue).get());
  }

  public static final class Words extends ListResourceBundle {
    @Override protected Object[][] getContents() { return new Object[][]{{"hello", "Hallo"}, {"n", 3}}; }
  }
  private static void bundles() throws Exception {
    ResourceBundle b = ResourceBundle.getBundle("fixture.More$Words");
    same("Hallo", b.getString("hello"));
    same(3, b.getObject("n"));
    fails(MissingResourceException.class, () -> b.getString("none"));
    fails(MissingResourceException.class, () -> ResourceBundle.getBundle("fixture.none"));
    Properties p = new Properties();
    p.load(new StringReader("a = 1\n# note\nb: two\\\n  three\n"));
    same("1 twothree", p.getProperty("a") + " " + p.getProperty("b"));
    StringWriter out = new StringWriter();
    p.store(out, null);
    yes(out.toString().contains("a=1"), "stored");
    yes(!ServiceLoader.load(Runnable.class).iterator().hasNext(), "no services");
    same(null, More.class.getResource("none.txt"));
    same(null, More.class.getClassLoader().getResourceAsStream("none.txt"));
  }

  private static void zip() throws Exception {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    try (ZipOutputStream z = new ZipOutputStream(out)) { z.putNextEntry(new ZipEntry("a/b.txt")); z.write("text".getBytes()); z.closeEntry(); }
    try (ZipInputStream z = new ZipInputStream(new ByteArrayInputStream(out.toByteArray()))) {
      same("a/b.txt", z.getNextEntry().getName());
      same("text", new String(z.readAllBytes()));
      same(null, z.getNextEntry());
    }
    out.reset();
    try (GZIPOutputStream g = new GZIPOutputStream(out)) { g.write(new byte[1000]); }
    same(1000, new GZIPInputStream(new ByteArrayInputStream(out.toByteArray())).readAllBytes().length);
    Deflater d = new Deflater(9, true);
    d.setInput(new byte[500]);
    d.finish();
    byte[] packed = new byte[100];
    int n = d.deflate(packed);
    Inflater in = new Inflater(true);
    in.setInput(packed, 0, n);
    same(500, in.inflate(new byte[600]));
    yes(in.finished(), "finished");
    CRC32 crc = new CRC32();
    crc.update("123456789".getBytes());
    same(0xcbf43926L, crc.getValue());
  }

  static final class Xor extends MessageDigest {
    byte x;
    Xor() { super("XOR"); }
    @Override protected void engineUpdate(byte b) { x ^= b; }
    @Override protected void engineUpdate(byte[] b, int from, int n) { for (int i = 0; i < n; i++) x ^= b[from + i]; }
    @Override protected byte[] engineDigest() { return new byte[]{x}; }
    @Override protected void engineReset() { x = 0; }
  }
  /** Randomness an app brings itself, as a bundled TLS library does. */
  public static final class Fixed extends SecureRandomSpi {
    @Override protected void engineSetSeed(byte[] seed) {}
    @Override protected void engineNextBytes(byte[] b) { java.util.Arrays.fill(b, (byte) 7); }
    @Override protected byte[] engineGenerateSeed(int n) { return new byte[n]; }
  }
  public static final class Flip extends CipherSpi {
    @Override protected void engineSetMode(String mode) throws NoSuchAlgorithmException { if (!mode.equals("ECB")) throw new NoSuchAlgorithmException(mode); }
    @Override protected void engineSetPadding(String padding) {}
    @Override protected int engineGetBlockSize() { return 1; }
    @Override protected int engineGetOutputSize(int n) { return n; }
    @Override protected byte[] engineGetIV() { return null; }
    @Override protected AlgorithmParameters engineGetParameters() { return null; }
    @Override protected void engineInit(int op, java.security.Key key, SecureRandom r) {}
    @Override protected void engineInit(int op, java.security.Key key, java.security.spec.AlgorithmParameterSpec s, SecureRandom r) {}
    @Override protected void engineInit(int op, java.security.Key key, AlgorithmParameters p, SecureRandom r) {}
    @Override protected byte[] engineUpdate(byte[] in, int from, int n) { return engineDoFinal(in, from, n); }
    @Override protected int engineUpdate(byte[] in, int from, int n, byte[] out, int to) { return engineDoFinal(in, from, n, out, to); }
    @Override protected byte[] engineDoFinal(byte[] in, int from, int n) { byte[] out = new byte[n]; engineDoFinal(in, from, n, out, 0); return out; }
    @Override protected int engineDoFinal(byte[] in, int from, int n, byte[] out, int to) { for (int i = 0; i < n; i++) out[to + i] = (byte) ~in[from + i]; return n; }
  }
  public static final class Mine extends Provider {
    public Mine(String name) {
      super(name, 1.0, "the app's own");
      put("SecureRandom.SHA1PRNG", Fixed.class.getName());
      put("Cipher.FLIP", Flip.class.getName());
      put("Alg.Alias.Cipher.TURN", "FLIP");
      put("MessageDigest.GONE", "fixture.NoSuchClass");
      putService(new Service(this, "MessageDigest", "XOR", Xor.class.getName(), java.util.List.of("EXOR"), null));
      putService(new Service(this, "MessageDigest", "SHA-256", "made below", null, null) {
        @Override public Object newInstance(Object parameter) { return new Xor(); }
      });
    }
  }
  private static void providers() throws Exception {
    int before = Security.getProviders().length;
    Mine mine = new Mine("Mine");
    same(1, Security.insertProviderAt(mine, 1));
    same(-1, Security.addProvider(new Mine("Mine")));
    same(before + 1, Security.getProviders().length);
    yes(Security.getProviders()[0] == mine && Security.getProvider("Mine") == mine, "the app's provider");
    byte[] random = new byte[2];
    SecureRandom r = SecureRandom.getInstance("SHA1PRNG");
    r.nextBytes(random);
    same(new byte[]{7, 7}, random);
    yes(r.getProvider() == mine, "random's provider");
    yes(!java.util.UUID.randomUUID().equals(java.util.UUID.randomUUID()), "the platform's own randomness");
    same(new byte[]{3}, MessageDigest.getInstance("exor").digest(new byte[]{1, 2}));
    same(new byte[]{3}, MessageDigest.getInstance("SHA-256").digest(new byte[]{1, 2}));
    yes(MessageDigest.getInstance("XOR", "Mine") instanceof Xor && MessageDigest.getInstance("XOR").getProvider() == mine, "its class");
    yes(mine.getService("MessageDigest", "XOR").newInstance(null) instanceof Xor, "service");
    fails(NoSuchAlgorithmException.class, () -> MessageDigest.getInstance("GONE"));
    Cipher flip = Cipher.getInstance("TURN/ECB/NoPadding");
    flip.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(new byte[1], "FLIP"));
    same(new byte[]{-1, -2}, flip.doFinal(new byte[]{0, 1}));
    fails(NoSuchAlgorithmException.class, () -> Cipher.getInstance("FLIP/CBC/NoPadding"));
    yes(Security.getAlgorithms("Cipher").contains("FLIP") && Security.getProviders("MessageDigest.XOR").length == 1 && Security.getProviders("MessageDigest.NONE") == null, "queries");
    Security.removeProvider("Mine");
    same(32, MessageDigest.getInstance("SHA-256").digest().length);
    fails(NoSuchAlgorithmException.class, () -> MessageDigest.getInstance("XOR"));
    fails(NoSuchProviderException.class, () -> MessageDigest.getInstance("XOR", "Mine"));
    same(new byte[]{0}, MessageDigest.getInstance("XOR", mine).digest()); // it need not be in the list
    // Apps replace the device's old Bouncy Castle with their own, which goes last under the same name.
    Security.removeProvider("BC");
    fails(NoSuchProviderException.class, () -> MessageDigest.getInstance("SHA-256", "BC"));
    same(before, Security.addProvider(new Mine("BC")));
    same(1, MessageDigest.getInstance("SHA-256", "BC").digest().length);
    same(32, MessageDigest.getInstance("SHA-256").digest().length);
    Security.removeProvider("BC");
  }
  private static void ciphers() throws Exception {
    same(new byte[]{3}, new Xor().digest(new byte[]{1, 2}));
    SecretKeySpec key = new SecretKeySpec(new byte[16], "AES");
    Cipher c = Cipher.getInstance("AES/CBC/PKCS7Padding");
    c.init(Cipher.ENCRYPT_MODE, key, new IvParameterSpec(new byte[16]));
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    try (CipherOutputStream o = new CipherOutputStream(out, c)) { o.write("some text".getBytes()); }
    same(16, out.size());
    c.init(Cipher.DECRYPT_MODE, key, new IvParameterSpec(new byte[16]));
    same("some text", new String(new CipherInputStream(new ByteArrayInputStream(out.toByteArray()), c).readAllBytes()));
    c.init(Cipher.DECRYPT_MODE, new SecretKeySpec(new byte[]{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16}, "AES"), new IvParameterSpec(new byte[16]));
    fails(GeneralSecurityException.class, () -> c.doFinal(new byte[15]));
    SecretKeyFactory f = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA1");
    same(16, f.generateSecret(new PBEKeySpec("pw".toCharArray(), new byte[8], 10, 128)).getEncoded().length);
    fails(NoSuchAlgorithmException.class, () -> MessageDigest.getInstance("NONE"));
    MessageDigest sha = MessageDigest.getInstance("SHA-256");
    yes(MessageDigest.isEqual(sha.digest(new byte[0]), sha.digest()), "digest");
    KeyPairGenerator g = KeyPairGenerator.getInstance("RSA");
    g.initialize(1024);
    KeyPair pair = g.generateKeyPair();
    byte[] encoded = pair.getPublic().getEncoded();
    same(pair.getPublic(), KeyFactory.getInstance("RSA").generatePublic(new java.security.spec.X509EncodedKeySpec(encoded)));
    yes(Security.getProviders().length > 0 && Security.getProvider("AndroidKeyStore") != null, "providers");
    providers();
  }

  private static void streams() throws Exception {
    PipedInputStream in = new PipedInputStream();
    PipedOutputStream out = new PipedOutputStream(in);
    Thread t = new Thread(() -> { try (PrintWriter w = new PrintWriter(out)) { w.println("piped"); } });
    t.start();
    same("piped", new BufferedReader(new InputStreamReader(in)).readLine());
    t.join();
    DataOutputStream d = new DataOutputStream(new ByteArrayOutputStream() );
    d.writeDouble(1);
    same(8, d.size());
    PushbackInputStream push = new PushbackInputStream(new ByteArrayInputStream(new byte[]{1, 2}), 1);
    push.unread(push.read());
    same(1, push.read());
    StreamTokenizer tokens = new StreamTokenizer(new StringReader("a 12"));
    same(StreamTokenizer.TT_WORD, tokens.nextToken());
    same(StreamTokenizer.TT_NUMBER, tokens.nextToken());
    Reader upper = new FilterReader(new StringReader("ab")) { @Override public int read() throws IOException { int c = super.read(); return c < 0 ? c : Character.toUpperCase(c); } };
    same((int) 'A', upper.read());
    same("h\ufffd", new String(new byte[]{'h', (byte) 0xff}, StandardCharsets.UTF_8));
    PrintStream print = new PrintStream(new ByteArrayOutputStream(), true, "UTF-8");
    print.printf("%d", 1);
    yes(!print.checkError(), "printed");
  }

  private static void texts() {
    same("b, a", MessageFormat.format("{1}, {0}", "a", "b"));
    same("3 files", new ChoiceFormat("0#no files|1#one file|1<{0} files").format(3).replace("{0}", "3"));
    same("e\u0301", Normalizer.normalize("\u00e9", Normalizer.Form.NFD));
    java.text.BreakIterator w = java.text.BreakIterator.getWordInstance(Locale.US);
    w.setText("two words");
    same("0 3 4 9", w.first() + " " + w.next() + " " + w.next() + " " + w.next());
    yes(Collator.getInstance(Locale.US).compare("a", "B") < 0, "collated");
    same("SS", "\u00df".toUpperCase(Locale.GERMANY));
    same(1, "I".toLowerCase(new Locale("tr")).length());
    yes(Character.isLetter('\u00e9') && Character.UnicodeBlock.of('a') == Character.UnicodeBlock.BASIC_LATIN, "characters");
    same(2, Character.toChars(0x1f600).length);
    same("en-US", Locale.US.toLanguageTag());
    same("English", Locale.ENGLISH.getDisplayLanguage(Locale.US));
    same("zh-Hant-TW", Locale.forLanguageTag("zh-Hant-TW").toLanguageTag());
    same("USA", Locale.US.getISO3Country());
    same("a|b", String.join("|", "a", "b"));
    same("[a, b]", new StringTokenizer("a b").countTokens() == 2 ? Collections.list(new StringTokenizer("a b")).toString() : "");
  }

  static final class Lru<K, V> extends LinkedHashMap<K, V> {
    Lru() { super(4, .75f, true); }
    @Override protected boolean removeEldestEntry(Map.Entry<K, V> e) { return size() > 2; }
  }
  private static void collections() {
    Lru<String, Integer> lru = new Lru<>();
    lru.put("a", 1); lru.put("b", 2); lru.get("a"); lru.put("c", 3);
    same("{a=1, c=3}", lru.toString());
    TreeMap<String, Integer> tree = new TreeMap<>(Comparator.reverseOrder());
    tree.putAll(lru);
    same("{c=3, a=1}", tree.toString());
    same("a", tree.ceilingKey("b"));
    PriorityQueue<Base> queue = new PriorityQueue<>(Comparator.comparingInt((Base b) -> b.id).reversed());
    queue.add(new Base(1, "low")); queue.add(new Base(5, "high"));
    same("high", queue.poll().name);
    ConcurrentHashMap<String, List<Integer>> groups = new ConcurrentHashMap<>();
    groups.computeIfAbsent("x", k -> new CopyOnWriteArrayList<>()).add(1);
    same("{x=[1]}", groups.toString());
    fails(ConcurrentModificationException.class, () -> { List<Integer> l = new ArrayList<>(Arrays.asList(1, 2, 3)); for (Integer i : l) l.remove(i); });
    IdentityHashMap<Object, Integer> identity = new IdentityHashMap<>();
    identity.put(new Base(1, "a"), 1); identity.put(new Base(1, "a"), 1);
    same(2, identity.size());
    BitSet bits = new BitSet(); bits.set(3, 6);
    same("{3, 4, 5}", bits.toString());
    ConcurrentSkipListMap<Kind, String> byKind = new ConcurrentSkipListMap<>();
    byKind.put(Kind.LARGE, "l"); byKind.put(Kind.SMALL, "s");
    same("[SMALL, LARGE]", byKind.keySet().toString());
    ArrayDeque<Integer> deque = new ArrayDeque<>(Arrays.asList(1, 2, 3));
    same(3, deque.pollLast());
    Spliterator<Integer> split = new Spliterators.AbstractSpliterator<Integer>(3, 0) {
      int i;
      @Override public boolean tryAdvance(Consumer<? super Integer> to) { if (i == 3) return false; to.accept(i++); return true; }
    };
    same(3, StreamSupport.stream(split, false).mapToInt(Integer::intValue).sum());
  }

  private static void http() throws Exception {
    try (ServerSocket server = new ServerSocket(0, 5, InetAddress.getLoopbackAddress())) {
      Thread t = new Thread(() -> {
        try (Socket s = server.accept()) {
          BufferedReader in = new BufferedReader(new InputStreamReader(s.getInputStream()));
          String first = in.readLine();
          for (String line; !(line = in.readLine()).isEmpty();) if (line.startsWith("X-Mine")) first += " " + line;
          byte[] body = first.getBytes();
          s.getOutputStream().write(("HTTP/1.1 200 OK\r\nX-Theirs: 1\r\nContent-Length: " + body.length + "\r\nConnection: close\r\n\r\n").getBytes());
          s.getOutputStream().write(body);
        } catch (IOException e) { throw new UncheckedIOException(e); }
      });
      t.start();
      HttpURLConnection c = (HttpURLConnection) new URL("http://127.0.0.1:" + server.getLocalPort() + "/p?q=1").openConnection();
      c.setRequestProperty("X-Mine", "yes");
      c.setConnectTimeout(5000);
      c.setReadTimeout(5000);
      same(200, c.getResponseCode());
      same("1", c.getHeaderField("X-Theirs"));
      same("GET /p?q=1 HTTP/1.1 X-Mine: yes", new String(c.getInputStream().readAllBytes()));
      c.disconnect();
      t.join(5000);
    }
    fails(ConnectException.class, () -> new Socket(InetAddress.getLoopbackAddress(), 1));
    same("127.0.0.1", InetAddress.getByName("127.0.0.1").getHostAddress());
    URI uri = URI.create("https://a.b/c/../d?x=%20#f");
    same("/d", uri.normalize().getPath());
    CookieManager cookies = new CookieManager();
    cookies.put(URI.create("http://a.b/"), Collections.singletonMap("Set-Cookie", Collections.singletonList("k=v; Path=/")));
    same("[k=v]", cookies.getCookieStore().getCookies().toString());
  }

  private static void processes() throws Exception {
    Runtime r = Runtime.getRuntime();
    yes(r.availableProcessors() > 0 && r.maxMemory() > 0 && r.totalMemory() >= r.freeMemory(), "runtime");
    same("Linux", System.getProperty("os.name"));
    yes(System.getenv("HOME") == null || !System.getenv("HOME").startsWith("/Users"), "no host environment");
    yes(System.nanoTime() != 0 && System.identityHashCode(r) == System.identityHashCode(r), "clock");
    fails(IOException.class, () -> new ProcessBuilder("su").start());
  }

  private static void interrupts() throws Exception {
    AtomicReference<String> seen = new AtomicReference<>();
    Thread t = new Thread(() -> { try { Thread.sleep(60000); } catch (InterruptedException e) { seen.set("woken " + Thread.currentThread().isInterrupted()); } }, "sleeper");
    t.setUncaughtExceptionHandler((x, e) -> seen.set("caught " + e.getMessage()));
    t.start();
    t.interrupt();
    t.join(5000);
    same("woken false", seen.get());
    Thread bad = new Thread(() -> { throw new IllegalStateException("boom"); });
    bad.setUncaughtExceptionHandler((x, e) -> seen.set("caught " + e.getMessage()));
    bad.start();
    bad.join(5000);
    same("caught boom", seen.get());
    same(Thread.State.TERMINATED, bad.getState());
    yes(!Thread.getAllStackTraces().isEmpty(), "threads");
  }
}
