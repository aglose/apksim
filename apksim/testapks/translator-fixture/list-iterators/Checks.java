package fixture;

import java.util.AbstractList;
import java.util.ArrayList;
import java.util.Collection;
import java.util.ConcurrentModificationException;
import java.util.Iterator;
import java.util.List;
import java.util.ListIterator;
import java.util.NoSuchElementException;
import java.util.Stack;
import java.util.Vector;

/**
 * Android's limit-bounded ArrayList and Vector iterators (dev.apksim.ArtListIterators): hasNext() tests
 * {@code cursor < limit} captured at creation rather than OpenJDK's {@code cursor != size}.
 */
public final class Checks {
  private Checks() {}

  interface CustomIter {
    Iterator<String> iterator();
    ListIterator<String> listIterator();
    ListIterator<String> listIterator(int index);
  }

  static final class SubArrayList extends ArrayList<String> implements CustomIter {}

  static final class OverrideArrayList extends ArrayList<String> {
    int itrCalls;
    int listItr0Calls;
    int listItr1Calls;

    @Override
    public Iterator<String> iterator() {
      itrCalls++;
      return super.iterator();
    }

    @Override
    public ListIterator<String> listIterator() {
      listItr0Calls++;
      return super.listIterator();
    }

    @Override
    public ListIterator<String> listIterator(int index) {
      listItr1Calls++;
      return super.listIterator(index);
    }
  }

  static final class FakeSizeArrayList extends ArrayList<String> {
    @Override
    public int size() {
      return 100;
    }
  }

  static final class PlainAbstractList extends AbstractList<String> {
    private final String[] items;

    PlainAbstractList(String... items) {
      this.items = items;
    }

    @Override
    public String get(int index) {
      return items[index];
    }

    @Override
    public int size() {
      return items.length;
    }

    @Override
    public Iterator<String> iterator() {
      return super.iterator();
    }
  }

  static final class NonListCustom implements CustomIter {
    final List<String> backing = List.of("x", "y");

    @Override
    public Iterator<String> iterator() {
      return backing.iterator();
    }

    @Override
    public ListIterator<String> listIterator() {
      return backing.listIterator();
    }

    @Override
    public ListIterator<String> listIterator(int index) {
      return backing.listIterator(index);
    }
  }

  public static String run() {
    StringBuilder out = new StringBuilder();
    checkArrayListClearOnLast(out);
    checkArrayListGrowOnLast(out);
    checkArrayListModifyBeforeLastThrows(out);
    checkArrayListMutationsAndListIterator(out);
    checkVectorAndStack(out);
    checkSubclassesAndInterfaces(out);
    checkNonListAndNull(out);
    return out.toString();
  }

  private static void checkArrayListClearOnLast(StringBuilder out) {
    ArrayList<String> al = new ArrayList<>(List.of("a", "b"));
    StringBuilder seen = new StringBuilder();
    for (String s : al) {
      seen.append(s);
      if ("b".equals(s)) al.clear();
    }
    expect(out, "ArrayList clear on last", "ab", seen.toString());

    Iterable<String> it = new ArrayList<>(List.of("x"));
    seen.setLength(0);
    for (String s : it) {
      seen.append(s);
      ((List<String>) it).remove(0);
    }
    expect(out, "Iterable dispatch remove on last", "x", seen.toString());

    Collection<String> col = new ArrayList<>(List.of("p", "q"));
    seen.setLength(0);
    Iterator<String> ci = col.iterator();
    while (ci.hasNext()) {
      String s = ci.next();
      seen.append(s);
      if ("q".equals(s)) col.clear();
    }
    expect(out, "Collection dispatch clear on last", "pq", seen.toString());
  }

  private static void checkArrayListGrowOnLast(StringBuilder out) {
    ArrayList<String> al = new ArrayList<>(List.of("a", "b"));
    StringBuilder seen = new StringBuilder();
    for (String s : al) {
      seen.append(s);
      if ("b".equals(s)) al.add("c");
    }
    expect(out, "ArrayList add on last stops at limit", "ab", seen.toString());
    expect(out, "ArrayList size after add on last", 3, al.size());
  }

  private static void checkArrayListModifyBeforeLastThrows(StringBuilder out) {
    ArrayList<String> al = new ArrayList<>(List.of("a", "b", "c"));
    boolean threw = false;
    try {
      for (String s : al) {
        if ("a".equals(s)) al.clear();
      }
    } catch (ConcurrentModificationException e) {
      threw = true;
    }
    expect(out, "ArrayList clear before last throws CME", true, threw);
  }

  private static void checkArrayListMutationsAndListIterator(StringBuilder out) {
    ArrayList<String> al = new ArrayList<>(List.of("a", "b", "c"));
    Iterator<String> it = al.iterator();
    expect(out, "first next", "a", it.next());
    it.remove();
    expect(out, "after remove hasNext", true, it.hasNext());
    expect(out, "second next", "b", it.next());
    expect(out, "third next", "c", it.next());
    expect(out, "end after remove", false, it.hasNext());

    ArrayList<String> li = new ArrayList<>(List.of("1", "2"));
    ListIterator<String> lit = li.listIterator(1);
    expect(out, "listIterator(1) nextIndex", 1, lit.nextIndex());
    expect(out, "listIterator(1) previousIndex", 0, lit.previousIndex());
    expect(out, "listIterator(1) next", "2", lit.next());
    lit.set("2!");
    lit.add("3");
    expect(out, "listIterator after add hasNext", false, lit.hasNext());
    expect(out, "listIterator previous after add", "3", lit.previous());
    expect(out, "listIterator previous", "2!", lit.previous());
    expect(out, "listIterator contents", List.of("1", "2!", "3"), li);

    // Clear on last via listIterator()
    ArrayList<String> lc = new ArrayList<>(List.of("m", "n"));
    ListIterator<String> lci = lc.listIterator();
    StringBuilder seen = new StringBuilder();
    while (lci.hasNext()) {
      String s = lci.next();
      seen.append(s);
      if ("n".equals(s)) lc.clear();
    }
    expect(out, "listIterator clear on last", "mn", seen.toString());

    // Bounds check
    boolean oob = false;
    try {
      li.listIterator(4);
    } catch (IndexOutOfBoundsException e) {
      oob = true;
    }
    expect(out, "listIterator OOB", true, oob);

    // forEachRemaining reads current ArrayList.size (matching AOSP) and detects modification
    ArrayList<String> fe = new ArrayList<>(List.of("u", "v", "w"));
    Iterator<String> fei = fe.iterator();
    expect(out, "fe first", "u", fei.next());
    StringBuilder fes = new StringBuilder();
    fei.forEachRemaining(fes::append);
    expect(out, "forEachRemaining", "vw", fes.toString());
    boolean noSuch = false;
    try {
      fei.next();
    } catch (NoSuchElementException e) {
      noSuch = true;
    }
    expect(out, "next after forEachRemaining", true, noSuch);

    // ArrayList.Itr.forEachRemaining reads current size: clear() before it returns quietly without invoking consumer
    ArrayList<String> feClear = new ArrayList<>(List.of("a", "b"));
    Iterator<String> feClearIt = feClear.iterator();
    feClear.clear();
    StringBuilder feClearSeen = new StringBuilder();
    boolean feClearThrew = false;
    try {
      feClearIt.forEachRemaining(feClearSeen::append);
    } catch (ConcurrentModificationException e) {
      feClearThrew = true;
    }
    expect(out, "ArrayList clear before forEachRemaining does not throw", false, feClearThrew);
    expect(out, "ArrayList clear before forEachRemaining invokes nothing", "", feClearSeen.toString());

    // ArrayList.Itr.forEachRemaining modifying the list during iteration still throws CME
    ArrayList<String> feMod = new ArrayList<>(List.of("a", "b"));
    Iterator<String> feModIt = feMod.iterator();
    StringBuilder feModSeen = new StringBuilder();
    boolean feModThrew = false;
    try {
      feModIt.forEachRemaining(x -> {
        feModSeen.append(x);
        feMod.clear();
      });
    } catch (ConcurrentModificationException e) {
      feModThrew = true;
    }
    expect(out, "ArrayList clear inside forEachRemaining throws CME", true, feModThrew);
    expect(out, "ArrayList clear inside forEachRemaining saw first element", "a", feModSeen.toString());
  }

  private static void checkVectorAndStack(StringBuilder out) {
    Vector<String> v = new Vector<>(List.of("v1", "v2"));
    StringBuilder seen = new StringBuilder();
    for (String s : v) {
      seen.append(s);
      if ("v2".equals(s)) v.clear();
    }
    expect(out, "Vector clear on last", "v1v2", seen.toString());

    Stack<String> st = new Stack<>();
    st.push("s1");
    st.push("s2");
    seen.setLength(0);
    for (String s : st) {
      seen.append(s);
      if ("s2".equals(s)) st.clear();
    }
    expect(out, "Stack clear on last", "s1s2", seen.toString());

    Vector<String> vl = new Vector<>(List.of("a", "b"));
    ListIterator<String> vli = vl.listIterator();
    expect(out, "Vector listIterator next", "a", vli.next());
    vli.add("x");
    expect(out, "Vector listIterator next after add", "b", vli.next());
    expect(out, "Vector listIterator hasNext at end", false, vli.hasNext());
    expect(out, "Vector after add", List.of("a", "x", "b"), vl);

    // Vector.Itr.forEachRemaining uses this.limit (matching AOSP): clear() before it throws CME
    Vector<String> vfe = new Vector<>(List.of("a", "b"));
    Iterator<String> vfei = vfe.iterator();
    vfe.clear();
    StringBuilder vfeSeen = new StringBuilder();
    boolean vfeThrew = false;
    try {
      vfei.forEachRemaining(vfeSeen::append);
    } catch (ConcurrentModificationException e) {
      vfeThrew = true;
    }
    expect(out, "Vector clear before forEachRemaining throws CME", true, vfeThrew);
    expect(out, "Vector clear before forEachRemaining invokes nothing", "", vfeSeen.toString());
  }

  private static void checkSubclassesAndInterfaces(StringBuilder out) {
    OverrideArrayList ov = new OverrideArrayList();
    ov.add("k1");
    ov.add("k2");
    StringBuilder seen = new StringBuilder();
    for (String s : ov) {
      seen.append(s);
      if ("k2".equals(s)) ov.clear();
    }
    expect(out, "override iterator still runs and super is limit-bounded", "k1k2", seen.toString());
    expect(out, "override iterator call count", 1, ov.itrCalls);

    ov.add("m1");
    ListIterator<String> ovl = ((List<String>) ov).listIterator();
    expect(out, "override listIterator() runs via List", "m1", ovl.next());
    ov.clear();
    expect(out, "override super.listIterator() limit-bounded", false, ovl.hasNext());
    expect(out, "override listIterator() call count", 1, ov.listItr0Calls);

    ov.add("n1");
    ListIterator<String> ovl1 = ((List<String>) ov).listIterator(0);
    expect(out, "override listIterator(0) runs via List", "n1", ovl1.next());
    ov.clear();
    expect(out, "override super.listIterator(0) limit-bounded", false, ovl1.hasNext());
    expect(out, "override listIterator(int) call count", 1, ov.listItr1Calls);

    SubArrayList sub = new SubArrayList();
    sub.add("i1");
    sub.add("i2");
    CustomIter ci = sub;
    seen.setLength(0);
    Iterator<String> cii = ci.iterator();
    while (cii.hasNext()) {
      String s = cii.next();
      seen.append(s);
      if ("i2".equals(s)) sub.clear();
    }
    expect(out, "app interface on ArrayList subclass", "i1i2", seen.toString());

    sub.add("j1");
    ListIterator<String> cil = ci.listIterator(0);
    expect(out, "app interface listIterator(0)", "j1", cil.next());
    sub.clear();
    expect(out, "app interface listIterator(0) limit-bounded", false, cil.hasNext());

    FakeSizeArrayList fake = new FakeSizeArrayList();
    fake.add("only");
    seen.setLength(0);
    for (String s : fake) {
      seen.append(s);
      fake.clear();
    }
    expect(out, "ArrayList subclass overriding size() uses JDK field", "only", seen.toString());
  }

  private static void checkNonListAndNull(StringBuilder out) {
    PlainAbstractList pal = new PlainAbstractList("a", "b");
    StringBuilder seen = new StringBuilder();
    for (String s : pal) seen.append(s);
    expect(out, "AbstractList super.iterator does not recurse", "ab", seen.toString());

    CustomIter nonList = new NonListCustom();
    seen.setLength(0);
    Iterator<String> nli = nonList.iterator();
    while (nli.hasNext()) seen.append(nli.next());
    expect(out, "app interface on non-List runs app implementation", "xy", seen.toString());

    boolean npe = false;
    try {
      List<String> nil = null;
      nil.iterator();
    } catch (NullPointerException e) {
      npe = true;
    }
    expect(out, "null list throws NPE", true, npe);
  }

  private static void expect(StringBuilder out, String label, Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) {
      out.append(label).append(": expected ").append(expected).append(", got ").append(actual).append('\n');
    }
  }
}
