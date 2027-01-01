package android.util;

import java.util.Arrays;

/** Keys in order of their hash codes with an optional value each: what ArrayMap and ArraySet are made of. */
class HashTable {
  int[] hashes;
  Object[] keys;
  Object[] values;
  int size;

  HashTable(int capacity, boolean map) {
    hashes = new int[capacity];
    keys = new Object[capacity];
    values = map ? new Object[capacity] : null;
  }

  static int hash(Object key) { return key == null ? 0 : key.hashCode(); }

  /** The key's index, or the complement of where it belongs. */
  int find(Object key) {
    int hash = hash(key), at = Arrays.binarySearch(hashes, 0, size, hash);
    if (at < 0) return at;
    int first = at;
    while (first > 0 && hashes[first - 1] == hash) first--;
    int i = first;
    for (; i < size && hashes[i] == hash; i++) if (key == null ? keys[i] == null : key.equals(keys[i])) return i;
    return ~i;
  }

  void reserve(int wanted) {
    if (wanted <= keys.length) return;
    int next = Math.max(wanted, keys.length < 4 ? 4 : keys.length + (keys.length >> 1));
    hashes = Arrays.copyOf(hashes, next);
    keys = Arrays.copyOf(keys, next);
    if (values != null) values = Arrays.copyOf(values, next);
  }

  void insert(int at, Object key, Object value) {
    reserve(size + 1);
    int tail = size - at;
    System.arraycopy(hashes, at, hashes, at + 1, tail);
    System.arraycopy(keys, at, keys, at + 1, tail);
    hashes[at] = hash(key);
    keys[at] = key;
    if (values != null) {
      System.arraycopy(values, at, values, at + 1, tail);
      values[at] = value;
    }
    size++;
  }

  Object remove(int at) {
    check(at);
    Object old = values == null ? keys[at] : values[at];
    int tail = --size - at;
    System.arraycopy(hashes, at + 1, hashes, at, tail);
    System.arraycopy(keys, at + 1, keys, at, tail);
    keys[size] = null;
    if (values != null) {
      System.arraycopy(values, at + 1, values, at, tail);
      values[size] = null;
    }
    return old;
  }

  void clear() {
    Arrays.fill(keys, 0, size, null);
    if (values != null) Arrays.fill(values, 0, size, null);
    size = 0;
  }

  HashTable copy() {
    HashTable copy = new HashTable(0, values != null);
    copy.hashes = Arrays.copyOf(hashes, size);
    copy.keys = Arrays.copyOf(keys, size);
    if (values != null) copy.values = Arrays.copyOf(values, size);
    copy.size = size;
    return copy;
  }

  void check(int at) { if (at < 0 || at >= size) throw new ArrayIndexOutOfBoundsException(at); }
}
