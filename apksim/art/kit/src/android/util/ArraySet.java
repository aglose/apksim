package android.util;

import java.lang.reflect.Array;
import java.util.Collection;
import java.util.ConcurrentModificationException;
import java.util.Iterator;
import java.util.NoSuchElementException;
import java.util.Set;
import java.util.function.Consumer;
import java.util.function.Predicate;

public final class ArraySet<E> implements Collection<E>, Set<E> {
  private HashTable table;

  public ArraySet() { this(0); }
  public ArraySet(int capacity) { table = new HashTable(capacity, false); }
  public ArraySet(ArraySet<E> from) { table = from == null ? new HashTable(0, false) : from.table.copy(); }
  public ArraySet(Collection<? extends E> from) { this(0); if (from != null) addAll(from); }
  public ArraySet(E[] from) { this(0); if (from != null) for (E e : from) add(e); }

  @Override public void clear() { table.clear(); }
  public void ensureCapacity(int capacity) { table.reserve(capacity); }
  @Override public boolean contains(Object key) { return table.find(key) >= 0; }
  public int indexOf(Object key) { return table.find(key); }
  @SuppressWarnings("unchecked") public E valueAt(int index) { table.check(index); return (E) table.keys[index]; }
  @Override public boolean isEmpty() { return table.size == 0; }
  @Override public int size() { return table.size; }
  @Override public boolean add(E value) {
    int at = table.find(value);
    if (at >= 0) return false;
    table.insert(~at, value, null);
    return true;
  }
  public void addAll(ArraySet<? extends E> from) { for (int i = 0; i < from.size(); i++) add(from.valueAt(i)); }
  @Override public boolean addAll(Collection<? extends E> from) {
    boolean changed = false;
    for (E e : from) changed |= add(e);
    return changed;
  }
  @Override public boolean remove(Object value) {
    int at = table.find(value);
    if (at < 0) return false;
    table.remove(at);
    return true;
  }
  @SuppressWarnings("unchecked") public E removeAt(int index) { return (E) table.remove(index); }
  public boolean removeAll(ArraySet<? extends E> from) { return removeAll((Collection<?>) from); }
  @Override public boolean removeAll(Collection<?> from) {
    boolean changed = false;
    for (Object o : from) changed |= remove(o);
    return changed;
  }
  @Override public boolean retainAll(Collection<?> keep) { return removeIf(e -> !keep.contains(e)); }
  @Override public boolean removeIf(Predicate<? super E> filter) {
    int before = table.size;
    for (int i = table.size - 1; i >= 0; i--) if (filter.test(valueAt(i))) table.remove(i);
    return before != table.size;
  }
  @Override public void forEach(Consumer<? super E> action) { for (int i = 0; i < table.size; i++) action.accept(valueAt(i)); }
  @Override public boolean containsAll(Collection<?> all) {
    for (Object o : all) if (!contains(o)) return false;
    return true;
  }
  @Override public Object[] toArray() { return java.util.Arrays.copyOf(table.keys, table.size); }
  @SuppressWarnings("unchecked") @Override public <T> T[] toArray(T[] array) {
    if (array.length < table.size) array = (T[]) Array.newInstance(array.getClass().getComponentType(), table.size);
    System.arraycopy(table.keys, 0, array, 0, table.size);
    if (array.length > table.size) array[table.size] = null;
    return array;
  }
  @Override public Iterator<E> iterator() {
    return new Iterator<E>() {
      private int next, expected = table.size;
      private boolean current;
      @Override public boolean hasNext() { return next < expected; }
      @Override public E next() {
        if (expected != table.size) throw new ConcurrentModificationException();
        if (!hasNext()) throw new NoSuchElementException();
        current = true;
        return valueAt(next++);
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
    return this == o || o instanceof Set && ((Set<?>) o).size() == size() && containsAll((Set<?>) o);
  }
  @Override public int hashCode() {
    int sum = 0;
    for (int i = 0; i < table.size; i++) sum += table.hashes[i];
    return sum;
  }
  @Override public String toString() {
    StringBuilder out = new StringBuilder("{");
    for (int i = 0; i < table.size; i++) out.append(i > 0 ? ", " : "").append(table.keys[i] == this ? "(this Set)" : table.keys[i]);
    return out.append('}').toString();
  }
}
