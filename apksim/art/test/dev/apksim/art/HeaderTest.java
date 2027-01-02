package dev.apksim.art;

import dev.apksim.art.Vm.Obj;

/** Identity hashes read from object headers: the JVM's own, whatever state the object is in. */
public final class HeaderTest {
  private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

  private static void same(Object o, String what) {
    int hash = System.identityHashCode(o);
    check(Header.hash(o) == hash && Header.known(o) == hash, what);
  }

  public static void main(String[] args) throws Exception {
    // Without it everything below holds as well, only slower.
    if (System.getProperty("java.vm.name").contains("HotSpot") || System.getProperty("java.vm.name").contains("OpenJDK 64-Bit"))
      check(Header.SHIFT != 0, "this JVM's object header is not known");
    check(Header.hash(null) == 0, "null");
    // The hash made here and the JVM's are one, in either order.
    for (Object o : new Object[]{new Object(), new Object[3], new int[2], "text", new Obj("Lp/A;")}) {
      int hash = Header.hash(o);
      check(hash != 0 && hash == System.identityHashCode(o), "first asked here");
      same(o, "asked again");
    }
    Object locked = new Object();
    synchronized (locked) { check(Header.hash(locked) == System.identityHashCode(locked), "hashed while locked"); same(locked, "locked"); }
    same(locked, "unlocked again");
    Object waited = new Object(); // has a full monitor, whose address takes the place of the hash
    synchronized (waited) { waited.wait(1); same(waited, "inflated"); }
    same(waited, "after a wait");
    Object[] moved = new Object[2000];
    int[] hashes = new int[moved.length];
    for (int i = 0; i < moved.length; i++) hashes[i] = Header.hash(moved[i] = new Object[1]);
    System.gc();
    for (int i = 0; i < moved.length; i++) check(Header.known(moved[i]) == hashes[i], "moved by a collection");

    // An array that nobody hashed is in no table by identity. One with a type is found, also while it is locked.
    ArrayTypes types = new ArrayTypes();
    Object[] typed = new Object[1], plain = new Object[1];
    types.put(typed, "[Lp/A;");
    check("[Lp/A;".equals(types.get(typed)) && types.get(plain) == null, "types");
    synchronized (typed) { check("[Lp/A;".equals(types.get(typed)), "locked array"); }
    synchronized (plain) { check(types.get(plain) == null, "locked array without a type"); }
    System.identityHashCode(plain);
    check(types.get(plain) == null, "hashed array without a type");
    System.out.println("Header hashes passed");
  }
}
