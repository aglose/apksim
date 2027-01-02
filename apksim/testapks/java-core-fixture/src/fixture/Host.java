package fixture;

import static fixture.Check.*;

import android.content.Context;
import android.net.*;
import android.util.*;
import android.util.Base64;
import java.io.*;
import java.net.MalformedURLException;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.*;
import java.util.*;
import java.util.stream.Collectors;
import javax.net.ssl.*;

/** Java that differs on Android, its files, and android.util. */
public final class Host {
  static class Row<K, V> extends Pair<K, V> { Row(K k, V v) { super(k, v); } }

  public static void run(Context context) throws Exception {
    Lang.all();
    files(context);
    identity(context);
    security();
    util(context);
    network(context);
  }

  private static void watch(Path dir) throws Exception {
    try (WatchService service = dir.getFileSystem().newWatchService()) {
      WatchKey key = dir.register(service, StandardWatchEventKinds.ENTRY_CREATE, StandardWatchEventKinds.ENTRY_DELETE);
      yes(service.poll() == null, "nothing yet");
      Path made = Files.write(dir.resolve("watched"), new byte[1]);
      same(key, service.poll(5, java.util.concurrent.TimeUnit.SECONDS));
      WatchEvent<?> event = key.pollEvents().get(0);
      same(StandardWatchEventKinds.ENTRY_CREATE, event.kind());
      same("watched", event.context().toString());
      same(dir, key.watchable());
      yes(key.reset(), "goes on");
      Files.delete(made);
      same(key, service.poll(5, java.util.concurrent.TimeUnit.SECONDS));
      same(StandardWatchEventKinds.ENTRY_DELETE, key.pollEvents().get(0).kind());
      key.cancel();
      yes(!key.isValid() && !key.reset(), "cancelled");
    }
  }

  /** Text made with a constructor, asked for by a class of the library. */
  private static final class Named { @Override public String toString() { return new String(new char[]{'n', '1'}); } }

  private static void files(Context context) throws Exception {
    File dir = new File(context.getFilesDir(), "sub/deep");
    yes(!dir.exists() && dir.mkdirs() && dir.isDirectory(), "made");
    File file = new File(dir, "a.txt");
    try (Writer w = new FileWriter(file)) { w.write("one\ntwo\n"); }
    same(8L, file.length());
    Path path = file.toPath();
    same(Arrays.asList("one", "two"), Files.readAllLines(path));
    Files.write(path, "three\n".getBytes(), StandardOpenOption.APPEND);
    same("three", Files.lines(path).skip(2).collect(Collectors.joining()));
    Path copy = Files.copy(path, dir.toPath().resolve("b.txt"));
    fails(FileAlreadyExistsException.class, () -> Files.copy(path, copy));
    try (DirectoryStream<Path> all = Files.newDirectoryStream(dir.toPath(), "*.txt")) {
      Set<String> names = new TreeSet<>();
      for (Path p : all) names.add(p.getFileName().toString());
      same("[a.txt, b.txt]", names.toString());
    }
    try (FileChannel ch = FileChannel.open(copy, StandardOpenOption.READ, StandardOpenOption.WRITE)) {
      java.nio.ByteBuffer b = java.nio.ByteBuffer.wrap("ONE".getBytes());
      same(3, ch.write(b, 0));
      ch.truncate(3);
      same(3L, ch.size());
      yes(ch.tryLock() != null, "locked");
    }
    same("ONE", new String(Files.readAllBytes(copy)));
    try (RandomAccessFile raf = new RandomAccessFile(file, "rw")) {
      raf.seek(4);
      same("two", raf.readLine());
      raf.setLength(3);
    }
    same("one", new Scanner(file).next());
    watch(dir.toPath());
    yes(file.renameTo(new File(dir, "c.txt")) && !file.exists(), "renamed");
    same(2, dir.list().length);
    fails(NoSuchFileException.class, () -> Files.readAllBytes(path));
    FileNotFoundException none = fails(FileNotFoundException.class, () -> new FileInputStream(file));
    yes(none.getMessage().endsWith("a.txt: open failed: ENOENT (No such file or directory)"), none.getMessage());
    fails(FileNotFoundException.class, () -> new FileOutputStream("/system/x"));
    yes(!new File("/Users").exists() && !new File("/etc/passwd").exists(), "no host files");
    File temp = File.createTempFile("tmp", ".x");
    yes(temp.getPath().startsWith(context.getCacheDir().getPath()) && temp.exists() && temp.delete(), "temporary in the cache folder");
    Path walk = context.getFilesDir().toPath();
    same(5L, Files.walk(walk).count());
    try (InputStream in = new File(dir, "c.txt").toURI().toURL().openStream()) { same((int) 'o', in.read()); }
  }

  private static void identity(Context context) throws Exception {
    ClassLoader loader = Host.class.getClassLoader();
    same("dalvik.system.PathClassLoader", loader.getClass().getName());
    yes(loader == context.getClassLoader() && loader.loadClass("fixture.Lang") == Lang.class, "one loader");
    fails(ClassNotFoundException.class, () -> Class.forName("fixture.None"));
    fails(ClassNotFoundException.class, () -> Class.forName("dev.apksim.art.Vm"));
    same("java.lang.BootClassLoader", loader.getParent().getClass().getName());
    yes(String.class.getClassLoader() != loader && ArrayMap.class.getClassLoader() != loader, "platform classes are not the app's");
    same("Dalvik", System.getProperty("java.vm.name"));
    same("/", System.getProperty("file.separator"));
    same("\n", System.lineSeparator());
    same(null, System.getProperty("java.home.none"));
    yes(!System.getProperty("java.io.tmpdir").contains("/var/folders"), "no host folders");
    fails(IOException.class, () -> Runtime.getRuntime().exec("/bin/ls"));
    same("main", Thread.currentThread().getName());
    StackTraceElement top = new Throwable().getStackTrace()[0];
    same("fixture.Host.identity", top.getClassName() + "." + top.getMethodName());
    same("Landroid/content/Context;", "L" + Context.class.getName().replace('.', '/') + ";");
    yes(Class.forName("android.content.Context").getMethod("getFilesDir").getReturnType() == File.class, "platform members");
  }

  private static void security() throws Exception {
    KeyStore store = KeyStore.getInstance("AndroidKeyStore");
    store.load(null);
    yes(!store.containsAlias("none"), "an empty store");
    TrustManagerFactory trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
    trust.init((KeyStore) null);
    yes(trust.getTrustManagers()[0] instanceof X509TrustManager, "trust");
    SSLContext ssl = SSLContext.getInstance("TLS");
    ssl.init(null, trust.getTrustManagers(), null);
    yes(ssl.getSocketFactory().getSupportedCipherSuites().length > 0, "suites");
    yes(javax.net.SocketFactory.getDefault() != null, "sockets");
    KeyStore plain = KeyStore.getInstance(KeyStore.getDefaultType());
    plain.load(null, null);
    same(0, plain.size());
    URL url = new URL("https://example.com:8443/a?b=c#d");
    same(8443, url.getPort());
    same("b=c", url.getQuery());
    fails(MalformedURLException.class, () -> new URL("nothing"));
    same("a+b%26", URLEncoder.encode("a b&", "UTF-8"));
  }

  private static void network(Context context) throws Exception {
    ConnectivityManager manager = context.getSystemService(ConnectivityManager.class);
    yes(manager == context.getSystemService(Context.CONNECTIVITY_SERVICE), "one manager");
    Network network = manager.getActiveNetwork();
    NetworkCapabilities can = manager.getNetworkCapabilities(network);
    yes(can.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) && can.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        && can.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) && !can.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR), can.toString());
    yes(manager.getActiveNetworkInfo().isConnected() && !manager.getNetworkInfo(ConnectivityManager.TYPE_MOBILE).isConnected(), "the older answers");
    yes(!manager.isActiveNetworkMetered() && network.equals(Network.fromNetworkHandle(network.getNetworkHandle())), "a network");
    same("wlan0", manager.getLinkProperties(network).getInterfaceName());
    List<String> heard = Collections.synchronizedList(new ArrayList<>());
    java.util.concurrent.CountDownLatch all = new java.util.concurrent.CountDownLatch(1), none = new java.util.concurrent.CountDownLatch(1);
    ConnectivityManager.NetworkCallback callback = new ConnectivityManager.NetworkCallback() {
      @Override public void onAvailable(Network n) { heard.add("available " + n.equals(network)); }
      @Override public void onCapabilitiesChanged(Network n, NetworkCapabilities c) { heard.add("capabilities"); }
      @Override public void onLinkPropertiesChanged(Network n, LinkProperties p) { heard.add("link"); }
      @Override public void onBlockedStatusChanged(Network n, boolean blocked) { heard.add("blocked " + blocked + " " + Thread.currentThread().getName()); all.countDown(); }
    };
    manager.registerDefaultNetworkCallback(callback);
    yes(all.await(5, java.util.concurrent.TimeUnit.SECONDS), "told");
    same("[available true, capabilities, link, blocked false ConnectivityThread]", heard.toString());
    manager.unregisterNetworkCallback(callback);
    manager.unregisterNetworkCallback(callback);
    fails(IllegalArgumentException.class, () -> manager.unregisterNetworkCallback(new ConnectivityManager.NetworkCallback()));
    NetworkRequest mobile = new NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR).build();
    yes(!mobile.canBeSatisfiedBy(can) && new NetworkRequest.Builder().build().canBeSatisfiedBy(can), "matched");
    manager.requestNetwork(mobile, new ConnectivityManager.NetworkCallback() { @Override public void onUnavailable() { none.countDown(); } }, 20);
    yes(none.await(5, java.util.concurrent.TimeUnit.SECONDS), "unavailable");
  }

  private static void util(Context context) throws Exception {
    same("[n1]", Arrays.asList(new Named()).toString());
    // Desktop Java has it and Android has not: a library that asks catches the error, as Ktor does.
    same("java/lang/management/ManagementFactory",
        fails(NoClassDefFoundError.class, java.lang.management.ManagementFactory::getRuntimeMXBean).getMessage().replace('.', '/').replaceAll(".*(java/lang/management/ManagementFactory).*", "$1"));
    ArrayMap<String, Integer> map = new ArrayMap<>();
    for (String s : "the quick brown fox jumps over the lazy dog".split(" ")) map.merge(s, 1, Integer::sum);
    same(8, map.size());
    same(2, map.get("the"));
    yes(map.equals(new HashMap<>(map)) && new HashMap<>(map).equals(map) && map.hashCode() == new HashMap<>(map).hashCode(), "a map like others");
    for (int i = 0; i < map.size(); i++) yes(map.get(map.keyAt(i)).equals(map.valueAt(i)), "indexed");
    yes(map.keySet().retainAll(Arrays.asList("fox", "dog")) && map.size() == 2, "a live view");
    for (Iterator<Map.Entry<String, Integer>> it = map.entrySet().iterator(); it.hasNext();) if (it.next().getKey().equals("fox")) it.remove();
    same("{dog=1}", map.toString());
    ArraySet<Object> set = new ArraySet<>(Arrays.asList(3, null, "x", 3));
    same(3, set.size());
    yes(set.contains(null) && set.remove("x") && !set.contains("x"), "a set");
    same(new Pair<>("a", 1), Pair.create("a", 1));
    same("Pair{a 1}", new Row<>("a", 1).toString());
    same(new Range<>(2, 3), new Range<>(1, 3).intersect(2, 9));
    same("4/3", new Rational(8, 6).toString());
    same("AAEC/w==", Base64.encodeToString(new byte[]{0, 1, 2, -1}, Base64.NO_WRAP));
    same("AAEC_w", Base64.encodeToString(new byte[]{0, 1, 2, -1}, Base64.NO_WRAP | Base64.URL_SAFE | Base64.NO_PADDING));
    same(new byte[]{0, 1, 2, -1}, Base64.decode("AA\nEC/w", Base64.DEFAULT));
    same(2 * 77 + 4 + 1, Base64.encodeToString(new byte[116], Base64.DEFAULT).length());
    fails(IllegalArgumentException.class, () -> Base64.decode("A", Base64.DEFAULT));
    StringWriter out = new StringWriter();
    JsonWriter w = new JsonWriter(out);
    w.beginObject().name("a").value(1).name("b").beginArray().value("x\"\n").value(2.5).nullValue().value(true).endArray().endObject().close();
    same("{\"a\":1,\"b\":[\"x\\\"\\n\",2.5,null,true]}", out.toString());
    JsonReader r = new JsonReader(new StringReader(out.toString()));
    r.beginObject();
    same("a", r.nextName());
    same(1, r.nextInt());
    same("b", r.nextName());
    r.beginArray();
    same("x\"\n", r.nextString());
    same(2.5, r.nextDouble());
    same(JsonToken.NULL, r.peek());
    r.skipValue();
    yes(r.nextBoolean() && !r.hasNext(), "the end");
    r.endArray();
    r.endObject();
    same(JsonToken.END_DOCUMENT, r.peek());
    fails(MalformedJsonException.class, () -> { JsonReader bad = new JsonReader(new StringReader("{a:1}")); bad.beginObject(); bad.nextName(); });
    AtomicFile atomic = new AtomicFile(new File(context.getFilesDir(), "atomic"));
    FileOutputStream write = atomic.startWrite();
    write.write(7);
    atomic.finishWrite(write);
    same(new byte[]{7}, atomic.readFully());
  }
}
