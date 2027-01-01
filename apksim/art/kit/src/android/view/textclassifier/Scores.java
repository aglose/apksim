package android.view.textclassifier;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Kinds with how sure a classifier is of each, surest first. */
final class Scores<T> {
  private final Map<T, Float> all = new HashMap<>();
  private final List<T> order = new ArrayList<>();
  void put(T kind, float score) {
    if (kind == null) throw new NullPointerException();
    if (score <= 0) { all.remove(kind); order.remove(kind); return; }
    if (all.put(kind, Math.min(1, score)) == null) order.add(kind);
    Collections.sort(order, (a, b) -> Float.compare(all.get(b), all.get(a)));
  }
  Scores<T> copy() { Scores<T> s = new Scores<>(); for (T t : order) s.put(t, all.get(t)); return s; }
  int size() { return order.size(); }
  T get(int i) { return order.get(i); }
  float score(T kind) { Float f = all.get(kind); return f == null ? 0 : f; }
  @Override public String toString() { return all.toString(); }
}
