package fixture;

import static fixture.Check.*;

import java.io.*;
import java.lang.invoke.*;
import java.lang.ref.*;
import java.lang.reflect.*;
import java.math.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.text.*;
import java.time.*;
import java.time.format.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import java.util.function.*;
import java.util.regex.*;
import java.util.stream.*;
import java.util.zip.*;
import javax.crypto.*;
import javax.crypto.spec.*;

/** Java as an app uses it. build.sh runs this on a JVM too, so what it expects is what Java does. */
public final class Lang {
  static class Small extends AbstractMap<String, Integer> {
    @Override public Set<Entry<String, Integer>> entrySet() {
      return new AbstractSet<Entry<String, Integer>>() {
        @Override public Iterator<Entry<String, Integer>> iterator() {
          return Arrays.<Entry<String, Integer>>asList(new SimpleEntry<>("a", 1), new SimpleEntry<>("b", 2)).iterator();
        }
        @Override public int size() { return 2; }
      };
    }
  }
  static class Counting extends AbstractList<Integer> {
    private int n = 3;
    @Override public Integer get(int i) { if (i >= n) throw new IndexOutOfBoundsException("" + i); return i * i; }
    @Override public int size() { return n; }
    @Override public void add(int at, Integer e) { n++; modCount++; }
    int changes() { return modCount; }
  }
  static class Upper extends FilterInputStream {
    Upper(InputStream in) { super(in); }
    @Override public int read() throws IOException { int c = super.read(); return c < 0 ? c : Character.toUpperCase(c); }
    @Override public int read(byte[] b, int off, int len) throws IOException {
      int n = super.read(b, off, len);
      for (int i = off; i < off + n; i++) b[i] = (byte) Character.toUpperCase(b[i]);
      return n;
    }
  }
  static class Direct extends ByteArrayOutputStream {
    byte[] raw() { return buf; }
    int used() { return count; }
  }
  static class Money extends Number implements Comparable<Money>, Cloneable, Serializable {
    final int cents;
    int[] shared = {1};
    Money(int cents) { this.cents = cents; }
    @Override public int intValue() { return cents / 100; }
    @Override public long longValue() { return intValue(); }
    @Override public float floatValue() { return cents / 100f; }
    @Override public double doubleValue() { return cents / 100.0; }
    @Override public int compareTo(Money o) { return Integer.compare(cents, o.cents); }
    @Override public boolean equals(Object o) { return o instanceof Money && ((Money) o).cents == cents; }
    @Override public int hashCode() { return cents; }
    @Override public Money clone() throws CloneNotSupportedException { return (Money) super.clone(); }
    @Override public String toString() { return "$" + cents / 100; }
  }
  static class Trouble extends IOException {
    final int code;
    Trouble(int code, Throwable cause) { super("trouble " + code, cause); this.code = code; }
  }
  interface Shape { double area(); default String about() { return "area " + area(); } }
  enum Op implements IntBinaryOperator {
    ADD { @Override public int applyAsInt(int a, int b) { return a + b; } },
    TIMES { @Override public int applyAsInt(int a, int b) { return a * b; } }
  }

  public static void main(String[] args) throws Exception { all(); System.out.println("fixture.Lang holds on this JVM"); }

  static void all() throws Exception {
    subclasses();
    exceptions();
    collections();
    reflection();
    threads();
    streams();
    text();
    time();
    crypto();
    atomics();
  }

  private static void subclasses() throws Exception {
    Small small = new Small();
    same("{a=1, b=2}", small.toString());
    same(2, small.get("b"));
    yes(small.equals(new HashMap<>(small)) && new HashMap<>(small).equals(small), "maps are equal both ways");
    same(new HashMap<>(small).hashCode(), small.hashCode());
    TreeMap<String, Integer> sorted = new TreeMap<>(Comparator.reverseOrder());
    sorted.putAll(small);
    same("b", sorted.firstKey());
    Counting list = new Counting();
    same(Arrays.asList(0, 1, 4), list);
    same("[0, 1, 4]", list.toString());
    list.add(9);
    same(1, list.changes());
    same(Arrays.asList(1, 4), new ArrayList<>(list.subList(1, 3)));
    BufferedReader in = new BufferedReader(new InputStreamReader(new Upper(new ByteArrayInputStream("one\ntwo".getBytes())), "UTF-8"));
    same("ONE", in.readLine());
    same("TWO", in.readLine());
    same(null, in.readLine());
    Direct direct = new Direct();
    new DataOutputStream(direct).writeInt(0x01020304);
    same(4, direct.used());
    same((byte) 3, direct.raw()[2]);
    Money[] money = {new Money(500), new Money(100), new Money(300)};
    Arrays.sort(money);
    same("[$1, $3, $5]", Arrays.toString(money));
    same(5, Collections.max(Arrays.asList(money)).intValue());
    Money copy = money[0].clone();
    yes(copy != money[0] && copy.equals(money[0]) && copy.shared == money[0].shared, "a shallow copy");
    same(3, new HashSet<>(Arrays.asList(money)).size());
    yes(new HashSet<>(Arrays.asList(money)).contains(new Money(300)), "found by its own equals");
    same("x$1", "x" + money[0]);
    same("$1|1.00", String.format(Locale.US, "%s|%.2f", money[0], money[0].doubleValue()));
    ClassValue<String> names = new ClassValue<String>() {
      @Override protected String computeValue(Class<?> type) { return type.getSimpleName(); }
    };
    same("Money", names.get(Money.class));
    Reader reader = new Reader() {
      private int left = 3;
      @Override public int read(char[] c, int off, int len) { if (left == 0) return -1; c[off] = (char) ('0' + left--); return 1; }
      @Override public void close() {}
    };
    same("321", new BufferedReader(reader).readLine());
    ByteArrayOutputStream saved = new ByteArrayOutputStream();
    new ObjectOutputStream(saved).writeObject(new ArrayList<>(Arrays.asList("a", 7, null)));
    same(Arrays.asList("a", 7, null), new ObjectInputStream(new ByteArrayInputStream(saved.toByteArray())).readObject());
  }

  private static void exceptions() {
    Trouble t = fails(Trouble.class, () -> { throw new Trouble(7, new IllegalStateException("why")); });
    same(7, t.code);
    same("why", t.getCause().getMessage());
    same("fixture.Lang$Trouble: trouble 7", t.toString());
    StringWriter out = new StringWriter();
    t.printStackTrace(new PrintWriter(out, true));
    yes(out.toString().contains("at fixture.Lang.") && out.toString().contains("Caused by: java.lang.IllegalStateException: why"), out.toString());
    yes(t.getStackTrace()[0].getClassName().startsWith("fixture.Lang"), t.getStackTrace()[0].toString());
    Exception e = new Exception("first");
    e.addSuppressed(t);
    yes(e.getSuppressed()[0] == t, "the same exception comes back");
    same("Index 5 out of bounds for length 2", fails(IndexOutOfBoundsException.class, () -> new ArrayList<>(Arrays.asList(1, 2)).get(5)).getMessage());
    fails(NumberFormatException.class, () -> Integer.parseInt("x"));
    fails(ArithmeticException.class, () -> System.out.println(1 / (t.code - 7)));
    fails(ClassCastException.class, () -> System.out.println(((String) (Object) t).length()));
    fails(ArrayStoreException.class, () -> { Object[] a = new String[1]; a[0] = 1; });
    fails(NegativeArraySizeException.class, () -> System.out.println(new int[t.code - 8].length));
    fails(ConcurrentModificationException.class, () -> { List<Integer> l = new ArrayList<>(Arrays.asList(1, 2, 3)); for (Integer i : l) l.remove(i); });
    fails(StackOverflowError.class, () -> deep(0));
    CompletableFuture<String> f = new CompletableFuture<>();
    f.completeExceptionally(t);
    yes(fails(ExecutionException.class, f::get).getCause() == t, "through a future");
  }
  private static int deep(int n) { return deep(n + 1) + 1; }

  private static void collections() {
    EnumMap<Op, Integer> byOp = new EnumMap<>(Op.class);
    byOp.put(Op.TIMES, 2);
    byOp.put(Op.ADD, 1);
    same("{ADD=1, TIMES=2}", byOp.toString());
    same(EnumSet.allOf(Op.class), EnumSet.of(Op.TIMES, Op.ADD));
    yes(EnumSet.noneOf(Op.class).isEmpty() && EnumSet.complementOf(EnumSet.of(Op.ADD)).contains(Op.TIMES), "enum sets");
    same(12, Op.valueOf("TIMES").applyAsInt(3, 4));
    fails(IllegalArgumentException.class, () -> Op.valueOf("NONE"));
    Map<String, Integer> counts = new TreeMap<>();
    for (String w : "a b a c a b".split(" ")) counts.merge(w, 1, Integer::sum);
    same("{a=3, b=2, c=1}", counts.toString());
    counts.computeIfPresent("c", (k, v) -> null);
    counts.computeIfAbsent("d", String::length);
    same("{a=3, b=2, d=1}", counts.toString());
    List<Map.Entry<String, Integer>> entries = new ArrayList<>(counts.entrySet());
    entries.sort(Map.Entry.<String, Integer>comparingByValue().reversed().thenComparing(Map.Entry.comparingByKey()));
    same("[a=3, b=2, d=1]", entries.toString());
    LinkedHashMap<Integer, Integer> lru = new LinkedHashMap<Integer, Integer>(8, 0.75f, true) {
      @Override protected boolean removeEldestEntry(Map.Entry<Integer, Integer> eldest) { return size() > 2; }
    };
    lru.put(1, 1); lru.put(2, 2); lru.get(1); lru.put(3, 3);
    same("{1=1, 3=3}", lru.toString());
    same("[1, 2, 3]", Stream.of(3, 1, 2).sorted().collect(Collectors.toList()).toString());
    same("{false=[1, 3], true=[2]}", Stream.of(1, 2, 3).collect(Collectors.partitioningBy(i -> i % 2 == 0)).toString());
    same(6, IntStream.rangeClosed(1, 3).sum());
    same("a,b", Stream.of(new Money(100), new Money(200)).map(m -> m.cents == 100 ? "a" : "b").collect(Collectors.joining(",")));
    PriorityQueue<Money> queue = new PriorityQueue<>(Comparator.comparingInt((Money m) -> m.cents).reversed());
    queue.add(new Money(1)); queue.add(new Money(9)); queue.add(new Money(5));
    same(9, queue.poll().cents);
    BitSet bits = new BitSet();
    bits.set(1, 4);
    same("{1, 2, 3}", bits.toString());
    fails(UnsupportedOperationException.class, () -> List.of(1).add(2));
    Iterator<Integer> it = Spliterators.iterator(Arrays.asList(1, 2).spliterator());
    same(1, it.next());
    IdentityHashMap<Object, String> identity = new IdentityHashMap<>();
    identity.put(new Money(1), "x");
    identity.put(new Money(1), "y");
    same(2, identity.size());
  }

  private static void reflection() throws Exception {
    List<String> calls = new ArrayList<>();
    Shape shape = (Shape) Proxy.newProxyInstance(Lang.class.getClassLoader(), new Class<?>[]{Shape.class, Runnable.class}, (self, m, a) -> {
      calls.add(m.getName() + (a == null ? 0 : a.length));
      if (m.getName().equals("area")) return 2.5;
      if (m.getName().equals("equals")) return self == a[0];
      return m.getReturnType() == String.class ? "proxied" : null;
    });
    same(2.5, shape.area());
    same("proxied", shape.about());
    ((Runnable) shape).run();
    yes(shape.equals(shape) && Proxy.isProxyClass(shape.getClass()), "a proxy");
    same(Arrays.asList("area0", "about0", "run0", "equals1"), calls);
    Constructor<Money> make = Money.class.getDeclaredConstructor(int.class);
    Money m = make.newInstance(250);
    Field cents = Money.class.getDeclaredField("cents");
    same(250, cents.getInt(m));
    same(250, cents.get(m));
    same(2, Money.class.getMethod("intValue").invoke(m));
    same("private static int fixture.Lang.deep(int)", Lang.class.getDeclaredMethod("deep", int.class).toString());
    InvocationTargetException wrapped = fails(InvocationTargetException.class, () -> Counting.class.getMethod("get", int.class).invoke(new Counting(), 8));
    same("8", wrapped.getCause().getMessage());
    same("class fixture.Lang$Money", Money.class.toString());
    ParameterizedType map = (ParameterizedType) Small.class.getGenericSuperclass();
    same("java.util.AbstractMap<java.lang.String, java.lang.Integer>", map.toString());
    same(Integer.class, map.getActualTypeArguments()[1]);
    yes(Modifier.isAbstract(Shape.class.getModifiers()) && Shape.class.isInterface() && Op.ADD.getDeclaringClass() == Op.class, "kinds");
    int[][] grid = (int[][]) Array.newInstance(int.class, 2, 3);
    same(3, grid[1].length);
    same("[[I", grid.getClass().getName());
    MethodHandles.Lookup lookup = MethodHandles.lookup();
    MethodHandle handle = lookup.findVirtual(String.class, "concat", MethodType.methodType(String.class, String.class));
    MethodHandle own = lookup.findStatic(Lang.class, "twice", MethodType.methodType(int.class, int.class));
    try {
      same("ab", (String) handle.invokeExact("a", "b"));
      same(10, (int) own.invoke(5));
      same("xy", (String) handle.bindTo("x").invokeWithArguments("y"));
    } catch (Throwable t) { throw new AssertionError(t); }
  }
  static int twice(int n) { return n * 2; }

  private static void threads() throws Exception {
    ExecutorService pool = Executors.newFixedThreadPool(3, r -> { Thread t = new Thread(r, "worker"); t.setDaemon(true); return t; });
    List<Callable<Integer>> work = new ArrayList<>();
    for (int i = 0; i < 5; i++) { int n = i; work.add(() -> n * n); }
    int sum = 0;
    for (Future<Integer> f : pool.invokeAll(work)) sum += f.get();
    same(30, sum);
    yes(pool.invokeAny(work) >= 0, "any");
    same("worker", pool.submit(() -> Thread.currentThread().getName()).get());
    same("4!", CompletableFuture.supplyAsync(() -> 4, pool).thenApply(n -> n + "!").get(5, TimeUnit.SECONDS));
    pool.shutdown();
    yes(pool.awaitTermination(5, TimeUnit.SECONDS), "ended");
    ScheduledExecutorService later = Executors.newScheduledThreadPool(1);
    CountDownLatch ticks = new CountDownLatch(3);
    ScheduledFuture<?> ticking = later.scheduleAtFixedRate(ticks::countDown, 0, 2, TimeUnit.MILLISECONDS);
    yes(ticks.await(5, TimeUnit.SECONDS), "ticks");
    ticking.cancel(false);
    later.shutdownNow();
    Thread t = new Thread() { @Override public void run() { setName("own"); } };
    t.start();
    t.join();
    same("own", t.getName());
    same(Thread.State.TERMINATED, t.getState());
    AtomicReference<Throwable> caught = new AtomicReference<>();
    Thread failing = new Thread(() -> { throw new IllegalStateException("gone"); });
    failing.setUncaughtExceptionHandler((who, e) -> caught.set(e));
    failing.start();
    failing.join();
    same("gone", caught.get().getMessage());
    InheritableThreadLocal<String> local = new InheritableThreadLocal<>();
    local.set("parent");
    AtomicReference<String> seen = new AtomicReference<>();
    Thread child = new Thread(() -> seen.set(local.get()));
    child.start();
    child.join();
    same("parent", seen.get());
    Object lock = new Object();
    synchronized (lock) { lock.wait(5); }
    fails(IllegalMonitorStateException.class, lock::notify);
    Thread.currentThread().interrupt();
    fails(InterruptedException.class, () -> Thread.sleep(1000));
    yes(!Thread.interrupted(), "the exception cleared it");
    Timer timer = new Timer(true);
    CountDownLatch fired = new CountDownLatch(1);
    timer.schedule(new TimerTask() { @Override public void run() { fired.countDown(); } }, 1);
    yes(fired.await(5, TimeUnit.SECONDS), "timer");
    timer.cancel();
    ReferenceQueue<Object> dead = new ReferenceQueue<>();
    WeakReference<Object> weak = new WeakReference<>(lock, dead);
    yes(weak.get() == lock && dead.poll() == null, "alive");
    same(499500, ForkJoinPool.commonPool().invoke(new Sum(0, 1000)));
  }
  static final class Sum extends RecursiveTask<Integer> {
    final int from, to;
    Sum(int from, int to) { this.from = from; this.to = to; }
    @Override protected Integer compute() {
      if (to - from < 100) { int s = 0; for (int i = from; i < to; i++) s += i; return s; }
      Sum left = new Sum(from, (from + to) / 2), right = new Sum((from + to) / 2, to);
      left.fork();
      return right.compute() + left.join();
    }
  }

  private static void streams() throws Exception {
    ByteArrayOutputStream raw = new ByteArrayOutputStream();
    try (ZipOutputStream zip = new ZipOutputStream(raw)) {
      zip.putNextEntry(new ZipEntry("a/b.txt"));
      zip.write("hello".getBytes(StandardCharsets.UTF_8));
      zip.closeEntry();
    }
    try (ZipInputStream zip = new ZipInputStream(new ByteArrayInputStream(raw.toByteArray()))) {
      same("a/b.txt", zip.getNextEntry().getName());
      same("hello", new Scanner(zip, "UTF-8").next());
    }
    Deflater deflater = new Deflater(Deflater.BEST_COMPRESSION);
    deflater.setInput(new byte[1000]);
    deflater.finish();
    byte[] small = new byte[100];
    int n = deflater.deflate(small);
    yes(deflater.finished() && n < 50, "deflated");
    Inflater inflater = new Inflater();
    inflater.setInput(small, 0, n);
    same(1000, inflater.inflate(new byte[2000]));
    CRC32 crc = new CRC32();
    crc.update("123456789".getBytes());
    same(0xCBF43926L, crc.getValue());
    ByteBuffer b = ByteBuffer.allocateDirect(16).order(ByteOrder.LITTLE_ENDIAN);
    b.putInt(1).putDouble(2.5).flip();
    same(1, b.getInt());
    same(2.5, b.getDouble());
    fails(BufferUnderflowException.class, b::get);
    same("\u00e9", StandardCharsets.UTF_8.decode(ByteBuffer.wrap(new byte[]{(byte) 0xc3, (byte) 0xa9})).toString());
    SequenceInputStream both = new SequenceInputStream(new ByteArrayInputStream(new byte[]{1}), new ByteArrayInputStream(new byte[]{2}));
    same(1, both.read());
    same(2, both.read());
    PipedInputStream pipe = new PipedInputStream();
    PipedOutputStream into = new PipedOutputStream(pipe);
    into.write(5);
    into.close();
    same(5, pipe.read());
    same(-1, pipe.read());
  }

  private static void text() {
    Matcher m = Pattern.compile("(?<key>\\w+)=(?<value>\\d+)").matcher("a=1, bc=22");
    StringBuffer out = new StringBuffer();
    while (m.find()) m.appendReplacement(out, m.group("value") + "=" + m.group("key"));
    m.appendTail(out);
    same("1=a, 22=bc", out.toString());
    same("1,234,567.89", new DecimalFormat("#,##0.00", new DecimalFormatSymbols(Locale.US)).format(1234567.891));
    same("00FF 3.142e+00", String.format(Locale.US, "%04X %.3e", 255, Math.PI));
    SimpleDateFormat f = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS", Locale.US);
    f.setTimeZone(TimeZone.getTimeZone("UTC"));
    same("1970-01-02T00:00:00.001", f.format(new Date(86400001L)));
    same("I have 2 of 3", MessageFormat.format("I have {0} of {1}", 2, "3"));
    same(new BigDecimal("0.3333"), BigDecimal.ONE.divide(new BigDecimal(3), 4, RoundingMode.HALF_UP));
    same("1267650600228229401496703205376", BigInteger.TWO.pow(100).toString());
    same("I\u0307".length(), "\u0130".toLowerCase(Locale.ROOT).length());
    same("e\u0301", Normalizer.normalize("\u00e9", Normalizer.Form.NFD));
    StringTokenizer t = new StringTokenizer("a b,c", " ,");
    same(3, t.countTokens());
    same("en-US", new Locale.Builder().setLanguage("en").setRegion("US").build().toLanguageTag());
    same("  x", String.join("", Collections.nCopies(2, " ")) + "x\n".trim());
  }

  private static void time() {
    ZonedDateTime z = ZonedDateTime.of(2024, 3, 10, 1, 30, 0, 0, ZoneId.of("America/New_York")).plusHours(1);
    same("2024-03-10T03:30-04:00[America/New_York]", z.toString());
    same(Duration.ofMinutes(90), Duration.between(Instant.EPOCH, Instant.ofEpochSecond(5400)));
    same("Tue, 2 Jan 2024", DateTimeFormatter.ofPattern("EEE, d MMM yyyy", Locale.US).format(LocalDate.of(2024, 1, 2)));
    same(LocalDate.of(2024, 2, 29), LocalDate.parse("2024-02-28").plusDays(1));
    fails(DateTimeParseException.class, () -> LocalDate.parse("nope"));
    Calendar c = new GregorianCalendar(TimeZone.getTimeZone("GMT"), Locale.US);
    c.setTimeInMillis(0);
    same(1970, c.get(Calendar.YEAR));
    same(DayOfWeek.THURSDAY, Instant.EPOCH.atZone(ZoneOffset.UTC).getDayOfWeek());
  }

  private static void crypto() throws Exception {
    byte[] hash = MessageDigest.getInstance("SHA-256").digest("abc".getBytes());
    same("ba7816bf", String.format("%02x%02x%02x%02x", hash[0], hash[1], hash[2], hash[3]));
    SecretKeySpec key = new SecretKeySpec(new byte[16], "AES");
    Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
    cipher.init(Cipher.ENCRYPT_MODE, key, new GCMParameterSpec(128, new byte[12]));
    byte[] secret = cipher.doFinal("hi".getBytes());
    same(18, secret.length);
    cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, new byte[12]));
    same("hi", new String(cipher.doFinal(secret)));
    secret[0]++;
    cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, new byte[12]));
    fails(AEADBadTagException.class, () -> cipher.doFinal(secret));
    Mac mac = Mac.getInstance("HmacSHA1");
    mac.init(new SecretKeySpec("key".getBytes(), "HmacSHA1"));
    same(20, mac.doFinal("x".getBytes()).length);
    SecretKeyFactory pbkdf = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256");
    same(32, pbkdf.generateSecret(new PBEKeySpec("pw".toCharArray(), new byte[8], 100, 256)).getEncoded().length);
    KeyPairGenerator pairs = KeyPairGenerator.getInstance("EC");
    pairs.initialize(256);
    KeyPair pair = pairs.generateKeyPair();
    Signature sign = Signature.getInstance("SHA256withECDSA");
    sign.initSign(pair.getPrivate());
    sign.update(hash);
    byte[] signature = sign.sign();
    sign.initVerify(pair.getPublic());
    sign.update(hash);
    yes(sign.verify(signature), "signed");
    fails(NoSuchAlgorithmException.class, () -> MessageDigest.getInstance("none"));
    yes(new SecureRandom().generateSeed(4).length == 4 && UUID.randomUUID().version() == 4, "random");
    same("f7ff9e8b-7bb2-309b-b0b8-3b1f9d8b8e2b".length(), UUID.nameUUIDFromBytes(new byte[3]).toString().length());
  }

  volatile int number;
  volatile Object object;
  private static final AtomicIntegerFieldUpdater<Lang> NUMBER = AtomicIntegerFieldUpdater.newUpdater(Lang.class, "number");
  private static final AtomicReferenceFieldUpdater<Lang, Object> OBJECT = AtomicReferenceFieldUpdater.newUpdater(Lang.class, Object.class, "object");
  private static final VarHandle HANDLE;
  private static final VarHandle SLOTS = MethodHandles.arrayElementVarHandle(Object[].class);
  static {
    try { HANDLE = MethodHandles.lookup().findVarHandle(Lang.class, "number", int.class); }
    catch (ReflectiveOperationException e) { throw new ExceptionInInitializerError(e); }
  }

  private static void atomics() {
    Lang o = new Lang();
    same(1, NUMBER.incrementAndGet(o));
    yes(NUMBER.compareAndSet(o, 1, 5) && !NUMBER.compareAndSet(o, 1, 6), "cas");
    yes(OBJECT.compareAndSet(o, null, "x") && OBJECT.getAndSet(o, "y").equals("x"), "references");
    same(5, (int) HANDLE.getVolatile(o));
    yes(HANDLE.compareAndSet(o, 5, 6), "handle cas");
    same(6, (int) HANDLE.getAndAdd(o, 4));
    HANDLE.setRelease(o, 3);
    same(3, o.number);
    Object[] slots = {null, "a"};
    yes(SLOTS.compareAndSet(slots, 0, null, "b"), "array cas");
    same("b", (Object) SLOTS.getAcquire(slots, 0));
    LongAdder adder = new LongAdder();
    adder.add(5);
    same(5L, adder.sum());
    AtomicReferenceArray<Money> array = new AtomicReferenceArray<>(2);
    Money m = new Money(1);
    yes(array.compareAndSet(1, null, m) && array.get(1) == m, "array");
  }
}
