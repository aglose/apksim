package dev.apksim.art;

import java.util.ArrayList;
import java.util.List;

/**
 * A method's name and descriptor, one object per VM, with what a call needs to know about the descriptor worked out
 * once. A call passes its arguments as DEX words: an int-like value or raw float bits in a long, a wide value in the
 * first of its two words, or a reference in a parallel Object array.
 */
final class MethodKey {
  static final byte INT = 0, WIDE = 1, UPPER = 2, REF = 3;

  final String name, descriptor, ret;
  private String text; // most keys are never asked for it
  final String[] params;
  private static int ids;
  /** Spreads keys over lookup tables. Equal numbers only cost speed. */
  final int id = ids += 0x9e3779b1;
  /** Each argument word's kind, after the receiver. */
  final byte[] words;
  /** I, J, L or V. */
  final char returns;
  /** Answered by the VM for every receiver, before any DEX method: getClass, wait and notify. */
  final boolean intrinsic;

  /** The keys of one VM. Flat, as an app has tens of thousands. Entries never go, so a reader takes no lock. */
  static final class Table {
    private volatile MethodKey[] table = new MethodKey[1 << 13];
    private int size;

    /** Reads each entry once: another thread may fill the empty one that ends the search. */
    private static MethodKey find(MethodKey[] t, String name, String descriptor) {
      int h = 31 * name.hashCode() + descriptor.hashCode();
      for (int at = (h ^ h >>> 15) & t.length - 1; ; at = at + 1 & t.length - 1) {
        MethodKey k = t[at];
        if (k == null || (k.name == name || k.name.equals(name)) && (k.descriptor == descriptor || k.descriptor.equals(descriptor))) return k;
      }
    }

    /** Where a key is or belongs. Only for the thread that may add one. */
    private static int slot(MethodKey[] t, String name, String descriptor) {
      int h = 31 * name.hashCode() + descriptor.hashCode(), at = (h ^ h >>> 15) & t.length - 1;
      for (MethodKey k; (k = t[at]) != null && !(k.name.equals(name) && k.descriptor.equals(descriptor)); ) at = at + 1 & t.length - 1;
      return at;
    }

    MethodKey key(String name, String descriptor) {
      MethodKey known = find(table, name, descriptor);
      return known != null ? known : add(name, descriptor);
    }

    /** For tests: whether anybody has named a method with this descriptor. */
    boolean knows(String descriptor) {
      return find(table, "", descriptor) != null;
    }

    private synchronized MethodKey add(String name, String descriptor) {
      MethodKey[] t = table;
      int at = slot(t, name, descriptor);
      if (t[at] != null) return t[at];
      // What depends on the descriptor alone is shared by its keys, about three for each.
      MethodKey made = name.isEmpty() ? new MethodKey("", descriptor) : new MethodKey(name, key("", descriptor));
      if (++size > table.length * 3 / 4) {
        MethodKey[] grown = new MethodKey[table.length * 2];
        for (MethodKey k : table) if (k != null) grown[slot(grown, k.name, k.descriptor)] = k;
        table = grown;
      }
      t = table;
      return t[slot(t, name, descriptor)] = made;
    }
  }

  private MethodKey(String name, MethodKey other) {
    this.name = name;
    descriptor = other.descriptor;
    params = other.params;
    ret = other.ret;
    words = other.words;
    returns = other.returns;
    intrinsic = intrinsic(name, descriptor);
  }

  private static boolean intrinsic(String name, String descriptor) {
    return name.equals("getClass") && descriptor.equals("()Ljava/lang/Class;") || Monitors.handles(name, descriptor);
  }

  /** Name and descriptor in one text. */
  String text() {
    String t = text;
    return t != null ? t : (text = name.concat(descriptor));
  }

  MethodKey(String name, String descriptor) {
    this.name = name;
    this.descriptor = descriptor;
    List<String> types = new ArrayList<>();
    int count = 0;
    int i = 1;
    while (descriptor.charAt(i) != ')') {
      int start = i;
      while (descriptor.charAt(i) == '[') i++;
      i = descriptor.charAt(i) == 'L' ? descriptor.indexOf(';', i) + 1 : i + 1;
      String t = descriptor.substring(start, i).intern();
      count += Vm.wide(t) ? 2 : 1;
      types.add(t);
    }
    params = types.toArray(String[]::new);
    ret = descriptor.substring(i + 1).intern();
    words = new byte[count];
    int w = 0;
    for (String t : params) {
      words[w++] = kind(t);
      if (Vm.wide(t)) words[w++] = UPPER;
    }
    returns = ret.equals("V") ? 'V' : letter(ret);
    intrinsic = intrinsic(name, descriptor);
  }

  static byte kind(String type) { return Vm.reference(type) ? REF : Vm.wide(type) ? WIDE : INT; }
  static char letter(String type) { return Vm.reference(type) ? 'L' : Vm.wide(type) ? 'J' : 'I'; }

  @Override public String toString() { return text(); }
}
