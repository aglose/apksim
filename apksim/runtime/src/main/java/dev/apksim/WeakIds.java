package dev.apksim;

import java.lang.ref.ReferenceQueue;
import java.lang.ref.WeakReference;

/**
 * A number for an object that stays the same while the object lives: a map with weak keys, so nothing is kept alive.
 * By identity (no equals or hashCode of the app's objects is called), or by equals for keys that are values: Compose
 * names a call that has no group of its own by a new, equal (parent identity, index) object each time it is asked,
 * and {@link #canonical} gives the first one seen, which the caller holds for as long as the number should last.
 * Main thread only.
 */
final class WeakIds {
  private final boolean byEquals;

  WeakIds() {
    this(false);
  }

  WeakIds(boolean byEquals) {
    this.byEquals = byEquals;
  }

  private static final class Entry extends WeakReference<Object> {
    final int hash;
    final int id;
    Entry next;

    Entry(Object key, int hash, int id, ReferenceQueue<Object> queue, Entry next) {
      super(key, queue);
      this.hash = hash;
      this.id = id;
      this.next = next;
    }
  }

  private final ReferenceQueue<Object> queue = new ReferenceQueue<>();
  private Entry[] table = new Entry[256];
  private int size;
  private int nextId = 1;

  /** The object's number, given on first sight. */
  int of(Object o) {
    return entry(o).id;
  }

  /** The key that stands for [o]: itself, or with byEquals the equal object first seen (while something holds it). */
  Object canonical(Object o) {
    Object key = entry(o).get();
    return key != null ? key : o;
  }

  private Entry entry(Object o) {
    expunge();
    int h = byEquals ? spread(o.hashCode()) : System.identityHashCode(o);
    for (Entry e = table[h & (table.length - 1)]; e != null; e = e.next) {
      if (e.hash != h) continue;
      Object key = e.get();
      if (key == o || (byEquals && key != null && key.equals(o))) return e;
    }
    if (size >= table.length * 3 / 4) grow();
    int i = h & (table.length - 1);
    Entry e = new Entry(o, h, nextId++, queue, table[i]);
    table[i] = e;
    size++;
    return e;
  }

  private static int spread(int h) {
    return h ^ (h >>> 16);
  }

  int size() {
    expunge();
    return size;
  }

  private void grow() {
    Entry[] old = table;
    table = new Entry[old.length * 2];
    for (Entry head : old) {
      for (Entry e = head; e != null; ) {
        Entry next = e.next;
        int i = e.hash & (table.length - 1);
        e.next = table[i];
        table[i] = e;
        e = next;
      }
    }
  }

  private void expunge() {
    for (Object r; (r = queue.poll()) != null; ) {
      Entry dead = (Entry) r;
      int i = dead.hash & (table.length - 1);
      Entry prev = null;
      for (Entry e = table[i]; e != null; prev = e, e = e.next) {
        if (e == dead) {
          if (prev == null) table[i] = e.next;
          else prev.next = e.next;
          size--;
          break;
        }
      }
    }
  }
}
