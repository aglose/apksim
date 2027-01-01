package dev.apksim.art;

/**
 * Code callable with DEX argument words, the receiver first. Compiled methods and adapters extend a generated subclass
 * per call shape (CallShapes) whose call method takes the words as JVM arguments. This entry is the interpreter's.
 */
abstract class CallCode {
  Vm vm;
  /** What an adapter calls. */
  CallTarget target;
  /** For a direct library call: the general one, with the same call shape. */
  CallCode next;
  /** Guest instructions executed here. Plain arithmetic: threads racing on one method can lose a few. */
  long count;

  /** Words start at index 0. A primitive result is left in p[0]. */
  abstract Object enter(long[] p, Object[] r);
}
