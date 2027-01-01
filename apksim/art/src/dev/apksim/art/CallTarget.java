package dev.apksim.art;

/** What a call reaches: a DEX method, a platform method, or a call site. */
abstract class CallTarget {
  /** The code compiled callers enter. Made on demand; replaced when a DEX method gets compiled. */
  CallCode entry;
  /** How many registers run() needs, and the first one with an argument word. Set by prepare(). */
  int size = 1, base;

  abstract MethodKey key();
  abstract boolean receiver();
  void prepare() { size = Math.max(1, words()); }
  /** Runs with the argument words in place. A primitive result is left in p[0]. */
  abstract Object run(Vm vm, long[] p, Object[] r);

  int words() { return key().words.length + (receiver() ? 1 : 0); }

  CallCode code(Vm vm) {
    CallCode e = entry;
    return e != null ? e : vm.jit.adapt(this);
  }
}
