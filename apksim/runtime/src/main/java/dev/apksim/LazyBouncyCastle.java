package dev.apksim;

import java.security.Provider;
import java.security.Security;
import java.util.Collection;
import java.util.Enumeration;
import java.util.Map;
import java.util.Set;

/**
 * Lazy JCA {@link Provider} registered under the name {@code "BC"} in place of Robolectric's eager
 * {@code BouncyCastleProvider}.
 *
 * <p>Robolectric's {@code AndroidTestEnvironment.<clinit>} instantiates {@code BouncyCastleProvider} eagerly,
 * loading ~709 BouncyCastle algorithm classes (~6-8 MB per process) even though JDK's built-in providers satisfy
 * almost every app's crypto and TLS calls. This stub stays registered at the end of the provider list and loads the
 * real {@code BouncyCastleProvider} only if an algorithm falls through to {@code "BC"} (for example {@code BKS}
 * keystores or explicit {@code "BC"} provider requests).
 *
 * <p>The provider it loads is the runtime's, relocated (scripts/relocate-libs.java): an app's own
 * {@code org.bouncycastle} classes are never the ones behind this one.
 *
 * <p>Off with {@code -Dapksim.lazyBouncyCastle=false} (A/B).
 */
public final class LazyBouncyCastle extends Provider {
  private static final boolean LAZY = !"false".equals(System.getProperty("apksim.lazyBouncyCastle"));
  private static volatile Provider cached;

  private final boolean ready;
  private volatile Provider real;

  private LazyBouncyCastle() {
    super("BC", "1.70", "BouncyCastle Security Provider (lazy)");
    this.ready = true;
  }

  /** Returns the provider to install as {@code "BC"} (lazy stub by default, or real BC when disabled). */
  public static Provider provider() {
    Provider p = cached;
    if (p != null) return p;
    synchronized (LazyBouncyCastle.class) {
      p = cached;
      if (p != null) return p;
      p = LAZY ? new LazyBouncyCastle() : loadReal();
      cached = p;
      return p;
    }
  }

  private static Provider loadReal() {
    try {
      return (Provider) Class.forName("apksim.relocated.org.bouncycastle.jce.provider.BouncyCastleProvider", true,
          LazyBouncyCastle.class.getClassLoader()).getDeclaredConstructor().newInstance();
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException("BouncyCastleProvider unavailable", e);
    }
  }

  private Provider materialize() {
    Provider p = real;
    if (p != null) return p;
    synchronized (this) {
      p = real;
      if (p != null) return p;
      p = loadReal();
      real = p;
      cached = p;
      Provider[] providers = Security.getProviders();
      int pos = -1;
      for (int i = 0; i < providers.length; i++) {
        if (providers[i] == this) {
          pos = i + 1;
          break;
        }
      }
      if (pos > 0) {
        Security.removeProvider("BC");
        Security.insertProviderAt(p, pos);
      }
      return p;
    }
  }

  @Override
  public Service getService(String type, String algorithm) {
    if (!ready) return super.getService(type, algorithm);
    if (real == null && "KeyStore".equalsIgnoreCase(type)
        && ("AndroidKeyStore".equalsIgnoreCase(algorithm) || "AndroidCAStore".equalsIgnoreCase(algorithm))) {
      return null;
    }
    return materialize().getService(type, algorithm);
  }

  @Override
  public Set<Service> getServices() {
    return ready ? materialize().getServices() : super.getServices();
  }

  @Override
  public Object get(Object key) {
    return ready ? materialize().get(key) : super.get(key);
  }

  @Override
  public String getProperty(String key) {
    return ready ? materialize().getProperty(key) : super.getProperty(key);
  }

  @Override
  public String getProperty(String key, String defaultValue) {
    return ready ? materialize().getProperty(key, defaultValue) : super.getProperty(key, defaultValue);
  }

  @Override
  public boolean containsKey(Object key) {
    return ready ? materialize().containsKey(key) : super.containsKey(key);
  }

  @Override
  public boolean containsValue(Object value) {
    return ready ? materialize().containsValue(value) : super.containsValue(value);
  }

  @Override
  public Set<Object> keySet() {
    return ready ? materialize().keySet() : super.keySet();
  }

  @Override
  public Set<Map.Entry<Object, Object>> entrySet() {
    return ready ? materialize().entrySet() : super.entrySet();
  }

  @Override
  public Collection<Object> values() {
    return ready ? materialize().values() : super.values();
  }

  @Override
  public Enumeration<Object> keys() {
    return ready ? materialize().keys() : super.keys();
  }

  @Override
  public Enumeration<Object> elements() {
    return ready ? materialize().elements() : super.elements();
  }

  @Override
  public Set<String> stringPropertyNames() {
    return ready ? materialize().stringPropertyNames() : super.stringPropertyNames();
  }

  @Override
  public int size() {
    return ready ? materialize().size() : super.size();
  }

  @Override
  public boolean isEmpty() {
    return ready ? materialize().isEmpty() : super.isEmpty();
  }
}
