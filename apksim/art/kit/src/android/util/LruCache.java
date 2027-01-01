package android.util;

import java.util.LinkedHashMap;
import java.util.Map;

public class LruCache<K, V> {
  private final LinkedHashMap<K, V> map = new LinkedHashMap<>(0, 0.75f, true);
  private int size, maxSize, puts, creates, evictions, hits, misses;

  public LruCache(int maxSize) {
    if (maxSize <= 0) throw new IllegalArgumentException("maxSize <= 0");
    this.maxSize = maxSize;
  }

  public void resize(int maxSize) {
    if (maxSize <= 0) throw new IllegalArgumentException("maxSize <= 0");
    synchronized (this) { this.maxSize = maxSize; }
    trimToSize(maxSize);
  }

  public final V get(K key) {
    if (key == null) throw new NullPointerException("key == null");
    synchronized (this) {
      V value = map.get(key);
      if (value != null) { hits++; return value; }
      misses++;
    }
    // Made without the lock, so another thread may put a value meanwhile: that one stays.
    V made = create(key);
    if (made == null) return null;
    V other;
    synchronized (this) {
      creates++;
      other = map.put(key, made);
      if (other != null) map.put(key, other); else size += sized(key, made);
    }
    if (other != null) {
      entryRemoved(false, key, made, other);
      return other;
    }
    trimToSize(maxSize);
    return made;
  }

  public final V put(K key, V value) {
    if (key == null || value == null) throw new NullPointerException("key == null || value == null");
    V old;
    synchronized (this) {
      puts++;
      size += sized(key, value);
      old = map.put(key, value);
      if (old != null) size -= sized(key, old);
    }
    if (old != null) entryRemoved(false, key, old, value);
    trimToSize(maxSize);
    return old;
  }

  public void trimToSize(int limit) {
    while (true) {
      K key;
      V value;
      synchronized (this) {
        if (size < 0 || map.isEmpty() && size != 0) throw new IllegalStateException(getClass().getName() + ".sizeOf() is reporting inconsistent results!");
        if (size <= limit || map.isEmpty()) return;
        Map.Entry<K, V> eldest = map.entrySet().iterator().next();
        key = eldest.getKey();
        value = eldest.getValue();
        map.remove(key);
        size -= sized(key, value);
        evictions++;
      }
      entryRemoved(true, key, value, null);
    }
  }

  public final V remove(K key) {
    if (key == null) throw new NullPointerException("key == null");
    V old;
    synchronized (this) {
      old = map.remove(key);
      if (old != null) size -= sized(key, old);
    }
    if (old != null) entryRemoved(false, key, old, null);
    return old;
  }

  protected void entryRemoved(boolean evicted, K key, V oldValue, V newValue) {}
  protected V create(K key) { return null; }
  protected int sizeOf(K key, V value) { return 1; }

  private int sized(K key, V value) {
    int n = sizeOf(key, value);
    if (n < 0) throw new IllegalStateException("Negative size: " + key + "=" + value);
    return n;
  }

  public final void evictAll() { trimToSize(-1); }
  public synchronized final int size() { return size; }
  public synchronized final int maxSize() { return maxSize; }
  public synchronized final int hitCount() { return hits; }
  public synchronized final int missCount() { return misses; }
  public synchronized final int createCount() { return creates; }
  public synchronized final int putCount() { return puts; }
  public synchronized final int evictionCount() { return evictions; }
  public synchronized final Map<K, V> snapshot() { return new LinkedHashMap<>(map); }

  @Override public synchronized final String toString() {
    int asked = hits + misses;
    return String.format("LruCache[maxSize=%d,hits=%d,misses=%d,hitRate=%d%%]", maxSize, hits, misses, asked == 0 ? 0 : 100 * hits / asked);
  }
}
