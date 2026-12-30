package dev.apksim.art;

import java.util.Arrays;

/**
 * Lets the registers of a compiled method share JVM locals. C1 writes down every local of a method, used or not, at each
 * place that can throw or call, which was a third of what compiled code took. So two registers of one kind whose values are
 * never needed at the same time get one local, a register that arrives as an argument stays in the argument's local, and a
 * value that nothing reads is not stored.
 *
 * <p>Works on the finished instructions, in place: a local's new number is never above its old one, so no instruction grows.
 */
final class LocalSharing {
  private final ClassBytes.Code code;
  private final int[] nodes; // by old local: which of the locals to share it is, or -1
  private final int[] kinds;
  private final int count, words, homes;

  /** Positions where parts of the code begin: whatever can be jumped to, and the edges of what a handler covers. */
  private int[] starts;
  private int[][] handlers; // by part: the parts to which its exceptions go
  private int[] first;      // by part: its first event
  private boolean[] falls;
  private long[][] in;

  /** By node: the group whose local it gets, or -1 for one that nothing reads. */
  final int[] group;
  /** Whether a node has a value before the first instruction. At most one of a group. */
  final boolean[] entry;
  /** By group. The first ones are the homes. */
  int[] groupKinds;
  int groups;

  /**
   * @param nodes by local number: the index in {@code kinds}, or -1 for a local to leave alone
   * @param homes the kinds of the arguments' locals
   * @param home by node: the argument it is, or -1
   */
  LocalSharing(ClassBytes.Code code, int[] nodes, int[] kinds, int[] homes, int[] home) {
    this.code = code;
    this.nodes = nodes;
    this.kinds = kinds;
    count = kinds.length;
    words = count + 63 >> 6;
    group = home.clone();
    entry = new boolean[count];
    groupKinds = Arrays.copyOf(homes, homes.length + count);
    groups = this.homes = homes.length;
    split();
    boolean changed = true;
    while (changed) {
      changed = false;
      for (int part = starts.length - 1; part >= 0; part--) {
        long[] live = scan(part, null, null);
        if (!Arrays.equals(live, in[part])) { in[part] = live; changed = true; }
      }
    }
    long[][] conflicts = new long[count][words];
    boolean[] used = new boolean[count];
    for (int part = 0; part < starts.length; part++) scan(part, conflicts, used);
    for (int i = 0; i < count; i++) if (has(in[0], i)) {
      entry[i] = used[i] = true;
      conflict(conflicts, i, in[0], -1);
    }
    group(conflicts, used);
  }

  private static boolean has(long[] set, int i) { return (set[i >> 6] >>> i & 1) != 0; }

  private int node(int event) {
    int local = code.events[event * 3 + 2];
    return local < nodes.length ? nodes[local] : -1;
  }
  private int position(int event) { return code.events[event * 3]; }
  private int kind(int event) { return code.events[event * 3 + 1]; }

  private void split() {
    boolean[] at = new boolean[code.length + 1];
    at[0] = true;
    code.parts(at);
    int n = 0;
    for (int i = 0; i < code.length; i++) if (at[i]) n++;
    starts = new int[n];
    for (int i = 0, j = 0; i < code.length; i++) if (at[i]) starts[j++] = i;
    first = new int[n + 1];
    falls = new boolean[n];
    int e = 0;
    for (int part = 0; part < n; part++) {
      first[part] = e;
      falls[part] = part + 1 < n;
      int end = part + 1 < n ? starts[part + 1] : code.length;
      for (; e < code.eventCount && position(e) < end; e++) if (kind(e) == ClassBytes.STOP) falls[part] = false;
    }
    first[n] = e;
    handlers = new int[n][0];
    code.covered((start, end, handler) -> {
      for (int part = part(start); part < starts.length && starts[part] < end; part++) {
        handlers[part] = Arrays.copyOf(handlers[part], handlers[part].length + 1);
        handlers[part][handlers[part].length - 1] = part(handler);
      }
    });
    in = new long[n][words];
  }

  private int part(int position) {
    int at = Arrays.binarySearch(starts, position);
    return at >= 0 ? at : -at - 2;
  }

  /** Whether the event is a store of what the one before it loaded, from a local of the same kind. */
  private boolean copies(int event, int from) {
    return event > from && kind(event) == ClassBytes.STORE && kind(event - 1) == ClassBytes.LOAD && node(event) >= 0 && node(event - 1) >= 0
        && kinds[node(event)] == kinds[node(event - 1)] && end(event - 1) == position(event);
  }
  private int end(int event) { return position(event) + (code.events[event * 3 + 2] > 255 ? 4 : 2); }

  /**
   * What is live where a part starts. A store that nothing reads needs nothing, nor does the load just before it.
   * With {@code conflicts} it also notes what is live together, and removes such stores.
   */
  private long[] scan(int part, long[][] conflicts, boolean[] used) {
    long[] always = new long[words];
    for (int h : handlers[part]) or(always, in[h]);
    long[] live = always.clone();
    if (falls[part]) or(live, in[part + 1]);
    for (int e = first[part + 1] - 1; e >= first[part]; e--) {
      int kind = kind(e);
      if (kind == ClassBytes.STOP) continue;
      if (kind == ClassBytes.JUMP) {
        or(live, in[part(code.target(code.events[e * 3 + 2]))]);
        continue;
      }
      int node = node(e);
      if (node < 0) continue;
      if (kind == ClassBytes.LOAD) {
        live[node >> 6] |= 1L << node;
        if (used != null) used[node] = true;
        continue;
      }
      boolean copy = copies(e, first[part]);
      if (!has(live, node)) {
        if (conflicts != null) {
          if (copy) { blank(e); blank(e - 1); }
          else discard(e, kinds[node] == 1);
        }
        if (copy) e--;
        continue;
      }
      if (conflicts != null) {
        used[node] = true;
        conflict(conflicts, node, live, copy ? node(e - 1) : -1);
      }
      if (!has(always, node)) live[node >> 6] &= ~(1L << node);
    }
    return live;
  }

  private static void or(long[] to, long[] from) { for (int i = 0; i < to.length; i++) to[i] |= from[i]; }

  /** A node and the others in a set cannot share, apart from one which holds the same value. */
  private void conflict(long[][] conflicts, int node, long[] live, int same) {
    for (int w = 0; w < words; w++) for (long rest = live[w]; rest != 0; rest &= rest - 1) {
      int other = w * 64 + Long.numberOfTrailingZeros(rest);
      if (other == node || other == same || kinds[other] != kinds[node]) continue;
      conflicts[node][w] |= 1L << other;
      conflicts[other][node >> 6] |= 1L << node;
    }
  }

  private void discard(int event, boolean wide) {
    code.discard(position(event), end(event), wide);
    code.events[event * 3 + 1] = ClassBytes.GONE;
  }

  private void blank(int event) {
    code.blank(position(event), end(event));
    code.events[event * 3 + 1] = ClassBytes.GONE;
  }

  private void group(long[][] conflicts, boolean[] used) {
    long[][] members = new long[groupKinds.length][];
    for (int i = 0; i < groups; i++) members[i] = new long[words];
    for (int i = 0; i < count; i++) {
      if (!used[i]) group[i] = -1;
      else if (group[i] >= 0) members[group[i]][i >> 6] |= 1L << i;
    }
    // Copies first, so that a value handed to a method in place of its call mostly stays where it is.
    for (int part = 0; part < starts.length; part++) for (int e = first[part] + 1; e < first[part + 1]; e++) if (copies(e, first[part])) {
      int to = node(e), from = node(e - 1);
      if (group[to] < 0 && group[from] < 0) assign(from, free(from, conflicts, members), members);
      if (group[to] < 0 && fits(to, group[from], conflicts, members)) assign(to, group[from], members);
      else if (group[from] < 0 && fits(from, group[to], conflicts, members)) assign(from, group[to], members);
    }
    for (int i = 0; i < count; i++) if (used[i] && group[i] < 0) assign(i, free(i, conflicts, members), members);
    for (int part = 0; part < starts.length; part++) for (int e = first[part] + 1; e < first[part + 1]; e++)
      if (copies(e, first[part]) && group[node(e)] == group[node(e - 1)]) { blank(e); blank(e - 1); }
  }

  private void assign(int node, int group, long[][] members) {
    this.group[node] = group;
    members[group][node >> 6] |= 1L << node;
  }

  private boolean fits(int node, int group, long[][] conflicts, long[][] members) {
    // What is read before anything is stored is 0, so an argument's local will not do, even one nobody needs.
    if (groupKinds[group] != kinds[node] || group < homes && entry[node]) return false;
    for (int w = 0; w < words; w++) if ((conflicts[node][w] & members[group][w]) != 0) return false;
    return true;
  }

  private int free(int node, long[][] conflicts, long[][] members) {
    for (int g = 0; g < groups; g++) if (fits(node, g, conflicts, members)) return g;
    groupKinds[groups] = kinds[node];
    members[groups] = new long[words];
    return groups++;
  }

  /** Writes the new numbers into the instructions, by group. */
  void renumber(int[] locals) {
    for (int e = 0; e < code.eventCount; e++) {
      int kind = kind(e), node = kind == ClassBytes.LOAD || kind == ClassBytes.STORE ? node(e) : -1;
      if (node >= 0 && group[node] >= 0) code.renumber(position(e), code.events[e * 3 + 2] > 255, locals[group[node]]);
    }
  }
}
