package fixture;

import java.util.ArrayList;
import java.util.HashMap;

/** Loops for scripts/art-bench.py. Each returns a checksum, so a fast wrong answer fails. */
public class Bench {
  interface Shape { int area(int n); }
  static class Square implements Shape {
    int side = 3;
    public int area(int n) { return side * n; }
    int get() { return side; }
  }
  static class Tall extends Square { @Override public int area(int n) { return side + n; } }
  static final class Round implements Shape { public int area(int n) { return n ^ 5; } }
  static class Point {
    int x, y;
    Point next;
    Point(int x, int y) { this.x = x; this.y = y; }
  }
  static final class Record {
    final Object key;
    Record(Object key) { this.key = key; }
    @Override public boolean equals(Object o) { return o instanceof Record && ((Record) o).key == key; }
    @Override public int hashCode() { return 7; }
  }

  int i;
  long j;
  Object ref;
  volatile int v;
  static int counter;

  public static int ints(int n) {
    int a = 1, b = 7;
    for (int i = 0; i < n; i++) { a = a * 31 + (b ^ i); b += a >>> 3; if ((a & 1) == 0) b--; }
    return a ^ b;
  }

  public static int longs(int n) {
    long a = 1, b = 0x9e3779b97f4a7c15L;
    for (int i = 0; i < n; i++) { a = a * b + (a >>> 7); b ^= a << 3; }
    return (int) (a ^ b >>> 32);
  }

  public static int floats(int n) {
    float a = 0;
    double d = 1;
    for (int i = 0; i < n; i++) { a = a * 0.5f + i; d = d * 0.25 + a; }
    return (int) (a + d);
  }

  public static int arrays(int n) {
    int[] a = new int[64];
    byte[] b = new byte[64];
    for (int i = 0; i < n; i++) { int k = i & 63; a[k] += b[(k + 1) & 63] + i; b[k] = (byte) a[k]; }
    int sum = 0;
    for (int x : a) sum += x;
    return sum;
  }

  public static int fields(int n) {
    Bench b = new Bench();
    b.ref = b;
    for (int i = 0; i < n; i++) { b.i += i; b.j += b.i; ((Bench) b.ref).i ^= 3; }
    return b.i + (int) b.j;
  }

  public static int volatiles(int n) {
    Bench b = new Bench();
    for (int i = 0; i < n; i++) { b.v += i; }
    return b.v;
  }

  public static int statics(int n) {
    counter = 0;
    for (int i = 0; i < n; i++) { counter += i & 15; }
    return counter;
  }

  static int add(int a, int b) { return a + b; }

  public static int calls(int n) {
    int s = 0;
    for (int i = 0; i < n; i++) s = add(s, i);
    return s;
  }

  public static int virtuals(int n) {
    Square q = new Square();
    int s = 0;
    for (int i = 0; i < n; i++) s += q.area(i) + q.get();
    return s;
  }

  public static int interfaces(int n) {
    Shape[] all = {new Square(), new Tall(), new Round()};
    int s = 0;
    for (int i = 0; i < n; i++) s += all[i % 3].area(i);
    return s;
  }

  public static int allocations(int n) {
    Point p = null;
    int s = 0;
    for (int i = 0; i < n; i++) { Point q = new Point(i, s); if ((i & 7) != 0) q.next = p; p = q; s += q.x - q.y; }
    return s + (p.next == null ? 0 : p.next.x);
  }

  public static int types(int n) {
    Object[] all = {new Square(), new Tall(), new Round(), "text", new int[0]};
    int s = 0;
    for (int i = 0; i < n; i++) {
      Object o = all[i % 5];
      if (o instanceof Square) s += ((Square) o).side;
      else if (o instanceof Shape) s++;
      else if (o instanceof String) s += 2;
    }
    return s;
  }

  static int fib(int n) { return n < 2 ? n : fib(n - 1) + fib(n - 2); }
  public static int recursion(int n) { return fib(n); }

  public static int library(int n) {
    HashMap<Integer, Integer> map = new HashMap<>();
    ArrayList<Object> list = new ArrayList<>();
    for (int i = 0; i < n; i++) {
      Integer key = i & 31;
      Integer old = map.get(key);
      map.put(key, old == null ? 1 : old + 1);
      if (list.size() > 100) list.clear();
      list.add(key);
    }
    return map.get(3) + list.size();
  }

  public static int strings(int n) {
    int s = 0;
    for (int i = 0; i < n; i++) {
      StringBuilder b = new StringBuilder();
      b.append("n").append(i).append(':').append(1.5f);
      s += b.toString().length();
    }
    return s;
  }

  public static int keys(int n) {
    HashMap<Object, Object> map = new HashMap<>();
    Object token = new Object();
    map.put(new Record(token), "a");
    int s = 0;
    for (int i = 0; i < n; i++) if (map.get(new Record(token)) != null) s++;
    return s;
  }

  public static int lambdas(int n) {
    int s = 0;
    for (int i = 0; i < n; i++) { int k = i; java.util.function.IntUnaryOperator f = x -> x + k; s += f.applyAsInt(1); }
    return s;
  }

  static synchronized int locked(int a) { return a + 1; }
  public static int locks(int n) {
    int s = 0;
    Object lock = new Object();
    for (int i = 0; i < n; i++) { s = locked(s); synchronized (lock) { s ^= 1; } }
    return s;
  }

  static int fail(int i) { if ((i & 1) == 0) throw new IllegalStateException(); return i; }
  public static int exceptions(int n) {
    int s = 0;
    for (int i = 0; i < n; i++) { try { s += fail(i); } catch (IllegalStateException e) { s--; } }
    return s;
  }

  public static int switches(int n) {
    int s = 0;
    for (int i = 0; i < n; i++) {
      switch (i & 7) { case 0: s++; break; case 1: s += 3; break; case 2: s ^= i; break; case 5: s -= 2; break; default: s += 7; }
      switch (i % 1000) { case 1: s++; break; case 100: s += 2; break; case 900: s += 3; break; }
    }
    return s;
  }
}
