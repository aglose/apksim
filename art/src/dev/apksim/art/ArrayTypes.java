package dev.apksim.art;

import java.lang.ref.ReferenceQueue;
import java.lang.ref.WeakReference;

/**
 * Component types of arrays the host sees as plain Object[]. Weak, by identity. Every store of a reference into an
 * array asks, so readers take no lock: a bucket gains entries at its head and only loses entries of collected arrays.
 */
final class ArrayTypes {
  static final class Entry extends WeakReference<Object> {
    final int hash;
    final String type;
    TypeLink component; // Vm.component's. Final fields make it safe to see from any thread
    Entry next;
    Entry(Object array, int hash, String type, ReferenceQueue<Object> queue, Entry next) {
      super(array, queue);
      this.hash = hash;
      this.type = type;
      this.next = next;
    }
  }

  private final ReferenceQueue<Object> queue = new ReferenceQueue<>();
  private volatile Entry[] table = new Entry[256];
  private int size;

  String get(Object array) {
    Entry known = entry(array);
    return known == null ? null : known.type;
  }

  Entry entry(Object array) {
    int hash = Header.known(array);
    if (hash == 0) return null; // put would have asked for it, and most arrays are never put here
    Entry[] t = table;
    for (Entry e = t[hash & t.length - 1]; e != null; e = e.next) if (e.hash == hash && e.refersTo(array)) return e;
    return null;
  }

  synchronized void put(Object array, String type) {
    for (Object dead; (dead = queue.poll()) != null;) unlink((Entry) dead);
    Entry[] t = table;
    if (size > t.length) {
      Entry[] grown = new Entry[t.length * 2];
      size = 0;
      for (Entry head : t) for (Entry e = head; e != null; e = e.next) {
        Object live = e.get();
        if (live != null) insert(grown, live, e.hash, e.type);
      }
      table = t = grown;
    }
    insert(t, array, Header.hash(array), type);
  }

  private void insert(Entry[] t, Object array, int hash, String type) {
    int at = hash & t.length - 1;
    t[at] = new Entry(array, hash, type, queue, t[at]);
    size++;
  }

  private void unlink(Entry dead) {
    Entry[] t = table;
    int at = dead.hash & t.length - 1;
    Entry before = null;
    for (Entry e = t[at]; e != null; before = e, e = e.next) {
      if (e != dead) continue;
      if (before == null) t[at] = e.next;
      else before.next = e.next;
      size--;
      return;
    }
  }
}
