package android.util;

import java.lang.reflect.Array;
import java.util.ArrayList;
import java.util.Collection;
import java.util.ConcurrentModificationException;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.NoSuchElementException;
import java.util.Objects;
import java.util.Set;

public final class ArrayMap<K, V> implements Map<K, V> {
  private final HashTable table;

  public ArrayMap() { this(0); }
  public ArrayMap(int capacity) { table = new HashTable(capacity, true); }
  public ArrayMap(ArrayMap<K, V> from) { table = from == null ? new HashTable(0, true) : from.table.copy(); }

  @Override public void clear() { table.clear(); }
  public void erase() { table.clear(); }
  public void ensureCapacity(int capacity) { table.reserve(capacity); }
  @Override public boolean containsKey(Object key) { return table.find(key) >= 0; }
  public int indexOfKey(Object key) { return table.find(key); }
  public int indexOfValue(Object value) {
    for (int i = 0; i < table.size; i++) if (Objects.equals(value, table.values[i])) return i;
    return -1;
  }
  @Override public boolean containsValue(Object value) { return indexOfValue(value) >= 0; }
  @SuppressWarnings("unchecked") @Override public V get(Object key) {
    int at = table.find(key);
    return at < 0 ? null : (V) table.values[at];
  }
  @SuppressWarnings("unchecked") public K keyAt(int index) { table.check(index); return (K) table.keys[index]; }
  @SuppressWarnings("unchecked") public V valueAt(int index) { table.check(index); return (V) table.values[index]; }
  @SuppressWarnings("unchecked") public V setValueAt(int index, V value) {
    table.check(index);
    V old = (V) table.values[index];
    table.values[index] = value;
    return old;
  }
  @Override public boolean isEmpty() { return table.size == 0; }
  @Override public int size() { return table.size; }
  @Override public V put(K key, V value) {
    int at = table.find(key);
    if (at >= 0) return setValueAt(at, value);
    table.insert(~at, key, value);
    return null;
  }
  public void putAll(ArrayMap<? extends K, ? extends V> from) { for (int i = 0; i < from.size(); i++) put(from.keyAt(i), from.valueAt(i)); }
  @Override public void putAll(Map<? extends K, ? extends V> from) {
    for (Map.Entry<? extends K, ? extends V> e : from.entrySet()) put(e.getKey(), e.getValue());
  }
  @SuppressWarnings("unchecked") @Override public V remove(Object key) {
    int at = table.find(key);
    return at < 0 ? null : (V) table.remove(at);
  }
  @SuppressWarnings("unchecked") public V removeAt(int index) { return (V) table.remove(index); }
  public boolean containsAll(Collection<?> keys) { return keySet().containsAll(keys); }
  public boolean removeAll(Collection<?> keys) { return keySet().removeAll(keys); }
  public boolean retainAll(Collection<?> keys) { return keySet().retainAll(keys); }
  @Override public Set<K> keySet() { return new View<>(0); }
  @Override public Collection<V> values() { return new View<>(1); }
  @Override public Set<Map.Entry<K, V>> entrySet() { return new View<>(2); }

  @Override public boolean equals(Object o) {
    if (this == o) return true;
    if (!(o instanceof Map) || ((Map<?, ?>) o).size() != size()) return false;
    Map<?, ?> other = (Map<?, ?>) o;
    for (int i = 0; i < table.size; i++) {
      Object value = other.get(table.keys[i]);
      if (!Objects.equals(value, table.values[i]) || value == null && !other.containsKey(table.keys[i])) return false;
    }
    return true;
  }
  @Override public int hashCode() {
    int sum = 0;
    for (int i = 0; i < table.size; i++) sum += table.hashes[i] ^ Objects.hashCode(table.values[i]);
    return sum;
  }
  @Override public String toString() {
    StringBuilder out = new StringBuilder("{");
    for (int i = 0; i < table.size; i++) {
      Object key = table.keys[i], value = table.values[i];
      out.append(i > 0 ? ", " : "").append(key == this ? "(this Map)" : key).append('=').append(value == this ? "(this Map)" : value);
    }
    return out.append('}').toString();
  }

  private final class Entry implements Map.Entry<K, V> {
    private final K key;
    private V value;
    Entry(int at) { key = keyAt(at); value = valueAt(at); }
    @Override public K getKey() { return key; }
    @Override public V getValue() { return value; }
    @Override public V setValue(V next) { value = next; return put(key, next); }
    @Override public boolean equals(Object o) {
      return o instanceof Map.Entry && Objects.equals(((Map.Entry<?, ?>) o).getKey(), key) && Objects.equals(((Map.Entry<?, ?>) o).getValue(), value);
    }
    @Override public int hashCode() { return Objects.hashCode(key) ^ Objects.hashCode(value); }
    @Override public String toString() { return key + "=" + value; }
  }

  /** The keys (0), values (1) or entries (2), reading and removing through the map. */
  private final class View<T> implements Set<T> {
    private final int kind;
    View(int kind) { this.kind = kind; }
    @SuppressWarnings("unchecked") private T at(int i) { return (T) (kind == 0 ? table.keys[i] : kind == 1 ? table.values[i] : new Entry(i)); }
    private int find(Object o) {
      if (kind == 0) return table.find(o);
      if (kind == 1) return indexOfValue(o);
      if (!(o instanceof Map.Entry)) return -1;
      int i = table.find(((Map.Entry<?, ?>) o).getKey());
      return i >= 0 && Objects.equals(((Map.Entry<?, ?>) o).getValue(), table.values[i]) ? i : -1;
    }
    @Override public int size() { return table.size; }
    @Override public boolean isEmpty() { return table.size == 0; }
    @Override public boolean contains(Object o) { return find(o) >= 0; }
    @Override public boolean add(T value) { throw new UnsupportedOperationException(); }
    @Override public boolean addAll(Collection<? extends T> all) { throw new UnsupportedOperationException(); }
    @Override public void clear() { table.clear(); }
    @Override public boolean remove(Object o) {
      int i = find(o);
      if (i < 0) return false;
      table.remove(i);
      return true;
    }
    @Override public boolean containsAll(Collection<?> all) {
      for (Object o : all) if (!contains(o)) return false;
      return true;
    }
    @Override public boolean removeAll(Collection<?> all) { return filter(all, true); }
    @Override public boolean retainAll(Collection<?> all) { return filter(all, false); }
    private boolean filter(Collection<?> all, boolean drop) {
      int before = table.size;
      for (int i = table.size - 1; i >= 0; i--) if (all.contains(at(i)) == drop) table.remove(i);
      return before != table.size;
    }
    private List<T> list() {
      List<T> out = new ArrayList<>(table.size);
      for (int i = 0; i < table.size; i++) out.add(at(i));
      return out;
    }
    @Override public Object[] toArray() { return list().toArray(); }
    @SuppressWarnings("unchecked") @Override public <A> A[] toArray(A[] array) {
      if (array.length < table.size) array = (A[]) Array.newInstance(array.getClass().getComponentType(), table.size);
      for (int i = 0; i < table.size; i++) array[i] = (A) at(i);
      if (array.length > table.size) array[table.size] = null;
      return array;
    }
    @Override public Iterator<T> iterator() {
      return new Iterator<T>() {
        private int next, expected = table.size;
        private boolean current;
        @Override public boolean hasNext() { return next < expected; }
        @Override public T next() {
          if (expected != table.size) throw new ConcurrentModificationException();
          if (!hasNext()) throw new NoSuchElementException();
          current = true;
          return at(next++);
        }
        @Override public void remove() {
          if (!current) throw new IllegalStateException();
          table.remove(--next);
          expected--;
          current = false;
        }
      };
    }
    @Override public boolean equals(Object o) {
      if (this == o) return true;
      return kind != 1 && o instanceof Set && ((Set<?>) o).size() == size() && containsAll((Set<?>) o);
    }
    @Override public int hashCode() {
      if (kind == 1) return System.identityHashCode(this);
      int sum = 0;
      for (int i = 0; i < table.size; i++) sum += kind == 0 ? table.hashes[i] : table.hashes[i] ^ Objects.hashCode(table.values[i]);
      return sum;
    }
    @Override public String toString() { return list().toString(); }
  }
}
