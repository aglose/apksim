package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.security.*;
import java.util.*;

/**
 * The app's list of security providers: the device's own, and what the app adds, removes or puts in front. The
 * list belongs to the app. The JDK's list is one for the whole process and could not load an app's classes, so a
 * provider in front there would break the JDK's own UUIDs and TLS too. A provider of the app reaches the JDK's
 * getInstance through a {@link Face}, which creates the app's classes in the app.
 */
final class GuestProviders {
  private static final String STRING = "Ljava/lang/String;", OBJECT = "Ljava/lang/Object;", PROVIDER = "Ljava/security/Provider;", SERVICE = "Ljava/security/Provider$Service;";
  private final Vm vm;
  private final List<Provider> all; // the device's, and the host half of each of the app's
  private final Map<Provider, Face> faces = new IdentityHashMap<>();
  private GuestProviders(Vm vm) { this.vm = vm; all = new ArrayList<>(GuestSecurity.device().values()); }
  private static GuestProviders of(Vm vm) { return vm.state(GuestProviders.class, GuestProviders::new); }

  private synchronized List<Provider> list() { return List.copyOf(all); }
  private Provider find(String name) {
    for (Provider p : list()) if (p.getName().equals(name)) return p;
    return null;
  }
  private synchronized int insert(Provider p, int position) {
    if (find(p.getName()) != null) return -1;
    int at = position < 1 || position > all.size() ? all.size() : position - 1;
    all.add(at, p);
    return at + 1;
  }
  private synchronized void remove(String name) { all.removeIf(p -> p.getName().equals(name)); }

  private synchronized Face face(Provider own) {
    return faces.computeIfAbsent(own, p -> new Face(vm, p));
  }

  /** What the JDK sees of an app's provider. As a {@link HostPeer} it is the app's provider again on the way back. */
  private static final class Face extends Provider implements HostPeer {
    private final Vm vm;
    private final Provider own;
    Face(Vm vm, Provider own) { super(own.getName(), own.getVersionStr(), own.getInfo()); this.vm = vm; this.own = own; }
    @Override public Obj apksim$guest() { return ((HostPeer) own).apksim$guest(); }
    @Override public Vm apksim$vm() { return vm; }
    @Override public void apksim$bind(Obj guest) { throw new AssertionError(); }
    @Override public Service getService(String type, String algorithm) {
      Service s = own.getService(type, algorithm);
      return s == null ? null : new Service(this, s.getType(), s.getAlgorithm(), s.getClassName(), null, null) {
        @Override public Object newInstance(Object parameter) throws NoSuchAlgorithmException {
          Object made = s instanceof HostPeer p ? vm.call(p.apksim$guest(), "newInstance", "(" + OBJECT + ")" + OBJECT, vm.bridge.toGuest(parameter)) : create(vm, s, vm.bridge.toGuest(parameter));
          return made instanceof Obj o ? vm.bridge.peer(o) : made;
        }
        @Override public boolean supportsParameter(Object parameter) {
          return s instanceof HostPeer ? s.supportsParameter(parameter) : supports(vm, s, parameter);
        }
        @Override public String toString() { return s.toString(); }
      };
    }
  }

  /** An instance of the class a service names: one of the app, as a rule. */
  private static Object create(Vm vm, Provider.Service s, Object parameter) throws NoSuchAlgorithmException {
    String type = "L" + s.getClassName().replace('.', '/') + ";";
    try {
      return parameter == null ? vm.construct(type) : vm.construct(type, "(Ljava/security/cert/CertStoreParameters;)V", parameter);
    } catch (Vm.Thrown t) {
      Throwable cause = vm.bridge.thrown(t);
      if (cause instanceof LinkageError || cause instanceof ReflectiveOperationException)
        throw new NoSuchAlgorithmException("Service class not found for " + s, cause);
      throw t;
    }
  }

  /** A service may name the key classes and encodings it takes. The JDK would look for the classes on the host. */
  private static boolean supports(Vm vm, Provider.Service s, Object parameter) {
    String classes = s.getAttribute("SupportedKeyClasses"), formats = s.getAttribute("SupportedKeyFormats");
    if (classes == null && formats == null || !(parameter instanceof Key key)) return true;
    if (formats != null && key.getFormat() != null) for (String f : formats.split("\\|")) if (f.trim().equalsIgnoreCase(key.getFormat())) return true;
    Object guest = vm.bridge.toGuest(key);
    if (classes != null) for (String c : classes.split("\\|")) if (vm.isInstance(guest, "L" + c.trim().replace('.', '/') + ";")) return true;
    return false;
  }

  /** A cipher's service may be registered for the whole transformation or for parts of it. */
  private static boolean has(Provider p, String type, String algorithm) {
    if (p.getService(type, algorithm) != null) return true;
    if (type.equals("KeyStore")) return p.getName().equals("BC") && !(p instanceof HostPeer) && (algorithm.equals("BKS") || algorithm.equals("BouncyCastle"));
    if (!type.equals("Cipher")) return false;
    String[] parts = algorithm.split("/");
    if (p.getService(type, parts[0].trim()) != null) return true;
    return parts.length == 3 && (p.getService(type, parts[0].trim() + "/" + parts[1].trim()) != null || p.getService(type, parts[0].trim() + "//" + parts[2].trim()) != null);
  }

  /** A library service's getInstance methods. A provider of the app answers first, in its place in the list. */
  static void service(HostHooks.Table t, String type, Core.Op plain, Core.Op named) {
    String kind = HostApi.type(type).getSimpleName();
    Core.Op given = Core.library(HostApi.type(type), type, "getInstance", "(" + STRING + PROVIDER + ")" + type);
    t.on(type, "getInstance(" + STRING + ")" + type, (vm, self, a) -> {
      String algorithm = (String) Objects.requireNonNull(a[0]);
      if (!algorithm.startsWith("Android")) for (Provider p : of(vm).list()) if (has(p, kind, algorithm)) {
        if (p instanceof HostPeer) return given.call(vm, null, new Object[]{algorithm, of(vm).face(p)});
        break;
      }
      return plain.call(vm, null, a);
    });
    t.on(type, "getInstance(" + STRING + STRING + ")" + type, (vm, self, a) -> {
      Provider p = of(vm).find((String) a[1]);
      if (p instanceof HostPeer) return given.call(vm, null, new Object[]{a[0], of(vm).face(p)});
      if (p == null && a[1] != null && GuestSecurity.device().containsKey((String) a[1])) throw new NoSuchProviderException("no such provider: " + a[1]);
      return named.call(vm, null, a);
    });
    t.on(type, "getInstance(" + STRING + PROVIDER + ")" + type, (vm, self, a) -> {
      Object p = a[1] == null ? null : vm.bridge.toHost(a[1], Provider.class);
      if (p instanceof HostPeer) return given.call(vm, null, new Object[]{a[0], of(vm).face((Provider) p)});
      return p == null ? given.call(vm, null, a) : named.call(vm, null, new Object[]{a[0], ((Provider) p).getName()});
    });
  }

  private static Object array(Vm vm, Collection<Provider> found) {
    if (found.isEmpty()) return null; // what a filter without a match answers
    Object[] out = found.stream().map(vm.bridge::toGuest).toArray();
    vm.registerArray(out, "[" + PROVIDER);
    return out;
  }
  private static List<Provider> filter(List<Provider> from, String filter, String value) {
    // "Type.Algorithm" or "Type.Algorithm Attribute" with a value.
    String[] words = filter.trim().split("\\s+", 2);
    int dot = words[0].indexOf('.');
    if (dot <= 0 || dot == words[0].length() - 1 || words.length == 1 && !value.isEmpty() || words.length == 2 && value.isEmpty()) throw new InvalidParameterException("Invalid filter");
    return from.stream().filter(p -> {
      Provider.Service s = p.getService(words[0].substring(0, dot), words[0].substring(dot + 1));
      if (s == null || words.length == 1) return s != null;
      String has = s.getAttribute(words[1]);
      if (has == null) return false;
      return words[1].equalsIgnoreCase("KeySize") ? Integer.parseInt(value.trim()) <= Integer.parseInt(has.trim()) : has.equalsIgnoreCase(value.trim());
    }).toList();
  }

  static void install(HostHooks.Table t) {
    String security = "Ljava/security/Security;";
    t.on(security, "getProvider(" + STRING + ")" + PROVIDER, (vm, self, a) -> vm.bridge.toGuest(of(vm).find((String) a[0])));
    t.on(security, "getProviders()[" + PROVIDER, (vm, self, a) -> array(vm, of(vm).list()));
    t.on(security, "getProviders(" + STRING + ")[" + PROVIDER, (vm, self, a) -> {
      String[] parts = ((String) a[0]).split(":", 2);
      return array(vm, filter(of(vm).list(), parts[0], parts.length == 1 ? "" : parts[1]));
    });
    t.on(security, "getProviders(Ljava/util/Map;)[" + PROVIDER, (vm, self, a) -> {
      List<Provider> left = of(vm).list();
      for (Map.Entry<?, ?> e : ((Map<?, ?>) vm.bridge.toHost(Objects.requireNonNull(a[0]), Map.class)).entrySet()) left = filter(left, (String) e.getKey(), (String) e.getValue());
      return array(vm, left);
    });
    t.on(security, "addProvider(" + PROVIDER + ")I", (vm, self, a) -> of(vm).insert((Provider) vm.bridge.toHost(Objects.requireNonNull(a[0]), Provider.class), 0));
    t.on(security, "insertProviderAt(" + PROVIDER + "I)I", (vm, self, a) -> of(vm).insert((Provider) vm.bridge.toHost(Objects.requireNonNull(a[0]), Provider.class), (int) a[1]));
    t.on(security, "removeProvider(" + STRING + ")V", (vm, self, a) -> { of(vm).remove((String) a[0]); return null; });
    t.on(security, "getAlgorithms(" + STRING + ")Ljava/util/Set;", (vm, self, a) -> {
      Set<String> names = new TreeSet<>();
      if (a[0] != null) for (Provider p : of(vm).list()) for (Provider.Service s : p.getServices())
        if (s.getType().equalsIgnoreCase((String) a[0])) names.add(s.getAlgorithm().toUpperCase(Locale.ENGLISH));
      return Collections.unmodifiableSet(names);
    });
    // An app that asks its provider for a service itself.
    Core.Op library = Core.library(Provider.Service.class, SERVICE, "newInstance", "(" + OBJECT + ")" + OBJECT);
    Core.Op takes = Core.library(Provider.Service.class, SERVICE, "supportsParameter", "(" + OBJECT + ")Z");
    t.on(SERVICE, "newInstance(" + OBJECT + ")" + OBJECT, (vm, self, a) -> service(vm, self) instanceof Provider.Service s && s.getProvider() instanceof HostPeer ? create(vm, s, a[0]) : library.call(vm, self, a));
    t.on(SERVICE, "supportsParameter(" + OBJECT + ")Z", (vm, self, a) -> service(vm, self) instanceof Provider.Service s && s.getProvider() instanceof HostPeer
        ? supports(vm, s, a[0] == null ? null : vm.bridge.toHost(a[0], Key.class)) ? 1 : 0 : takes.call(vm, self, a));
  }
  private static Object service(Vm vm, Object self) { return vm.bridge.toHost(self, Provider.Service.class); }
}
