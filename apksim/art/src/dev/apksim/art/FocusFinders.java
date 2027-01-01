package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;

/** android.view.FocusFinder, which arrow keys, scrolling views and lists search the next view with. */
final class FocusFinders implements Hosts.Peer {
  static final String TYPE = "Landroid/view/FocusFinder;";
  private static final int BACK = 1, NEXT = 2, LEFT = 17, UP = 33, RIGHT = 66;
  FocusFinders(Vm vm, Obj peer) {}
  static Obj getInstance(Vm vm) {
    Obj one = vm.allocate(TYPE);
    one.data = new FocusFinders(vm, one);
    return one;
  }
  View findNextFocus(View root, View focused, int direction) { return next((Group) root, (Widget) focused, null, direction); }
  View findNextFocusFromRect(View root, Obj from, int direction) { return next((Group) root, null, Rects.get(from), direction); }

  /** The view to focus from a view, or from a rectangle in the group's coordinates, or on entering the group. */
  static Widget next(Widget root, Widget from, int[] at, int direction) {
    Vm vm = root.vm;
    boolean touch = vm.framework.windows.touchMode;
    if (from == root) from = null;
    if (from != null) {
      int id = switch (direction) {
        case LEFT -> from.nextLeft; case UP -> from.nextUp; case RIGHT -> from.nextRight; case 130 -> from.nextDown; case NEXT -> from.nextForward; default -> -1;
      };
      if (id != -1 && root.find(id) instanceof Widget w && w.canTakeFocus()) return w;
    }
    ArrayList<Object> list = new ArrayList<>();
    vm.call(root.peer, "addFocusables", "(Ljava/util/ArrayList;I)V", list, direction);
    List<Widget> all = new ArrayList<>();
    for (Object o : list) if (((Obj) o).data instanceof Widget w) all.add(w);
    if (all.isEmpty()) return null;
    if (direction == BACK || direction == NEXT) return along(root, all, from, direction == NEXT);

    int[] src = at != null ? at : from != null ? bounds(root, from, true) : corner(root, direction);
    int w = src[2] - src[0], h = src[3] - src[1];
    int[] best = switch (direction) { // just out of the way on the wrong side
      case LEFT -> new int[] {src[0] + w + 1, src[1], src[2] + w + 1, src[3]};
      case RIGHT -> new int[] {src[0] - w - 1, src[1], src[2] - w - 1, src[3]};
      case UP -> new int[] {src[0], src[1] + h + 1, src[2], src[3] + h + 1};
      default -> new int[] {src[0], src[1] - h - 1, src[2], src[3] - h - 1};
    };
    Widget found = null;
    for (Widget one : all) {
      if (one == from || one == root) continue;
      int[] r = bounds(root, one, true);
      if (better(direction, src, r, best)) { best = r; found = one; }
    }
    return found;
  }

  /** Entering the group from its edge, where its scroll position shows it. */
  private static int[] corner(Widget root, int direction) {
    int x = root.scrollX, y = root.scrollY;
    if (direction == LEFT || direction == UP) { x += root.width; y += root.height; }
    return new int[] {x, y, x, y};
  }

  private static int[] bounds(Widget root, Widget w, boolean focused) {
    Vm vm = root.vm;
    Obj rect = Rects.make(vm, 0, 0, 0, 0);
    if (focused) vm.call(w.peer, "getFocusedRect", "(Landroid/graphics/Rect;)V", rect); else w.getDrawingRect(rect);
    if (w != root && root instanceof Group g) g.offsetDescendantRectToMyCoords(w, rect);
    return Rects.get(rect);
  }

  // Row by row from the top. Views that overlap vertically are one row, read in the direction of the layout.
  private static Widget along(Widget root, List<Widget> all, Widget from, boolean forward) {
    record Place(Widget w, int[] r) {}
    List<Place> places = new ArrayList<>();
    for (Widget w : all) places.add(new Place(w, bounds(root, w, false)));
    places.sort(Comparator.<Place>comparingInt(p -> p.r[1]).thenComparingInt(p -> p.r[3]));
    boolean rtl = root.getLayoutDirection() == 1;
    List<Widget> order = new ArrayList<>();
    for (int i = 0; i < places.size();) {
      int bottom = places.get(i).r[3], end = i + 1;
      while (end < places.size() && places.get(end).r[1] < bottom) bottom = Math.max(bottom, places.get(end++).r[3]);
      List<Place> row = new ArrayList<>(places.subList(i, end));
      row.sort(rtl ? Comparator.<Place>comparingInt(p -> -p.r[2]).thenComparingInt(p -> -p.r[0]) : Comparator.<Place>comparingInt(p -> p.r[0]).thenComparingInt(p -> p.r[2]));
      for (Place p : row) order.add(p.w);
      i = end;
    }
    int at = order.indexOf(from), n = order.size();
    return at < 0 ? order.get(forward ? 0 : n - 1) : order.get(Math.floorMod(at + (forward ? 1 : -1), n));
  }

  // Distances along a direction treat every direction as "towards growing numbers".
  private static int[] turned(int direction, int[] r) {
    return switch (direction) {
      case RIGHT -> new int[] {r[0], r[2], r[1], r[3]};
      case LEFT -> new int[] {-r[2], -r[0], r[1], r[3]};
      case UP -> new int[] {-r[3], -r[1], r[0], r[2]};
      default -> new int[] {r[1], r[3], r[0], r[2]};
    };
  }
  /** Whether one place is a better target than another: ahead at all, then in line with the source, then nearer. */
  private static boolean better(int direction, int[] source, int[] a, int[] b) {
    int[] s = turned(direction, source), one = turned(direction, a), two = turned(direction, b);
    if (!ahead(s, one)) return false;
    if (!ahead(s, two)) return true;
    boolean across = direction == LEFT || direction == RIGHT;
    if (beats(s, one, two, across)) return true;
    return !beats(s, two, one, across) && distance(s, one) < distance(s, two);
  }
  private static boolean ahead(int[] s, int[] d) { return (s[0] < d[0] || s[1] <= d[0]) && s[1] < d[1]; }
  private static boolean inLine(int[] s, int[] d) { return d[3] > s[2] && d[2] < s[3]; }
  private static boolean beats(int[] s, int[] a, int[] b, boolean across) {
    if (inLine(s, b) || !inLine(s, a)) return false;
    if (s[1] > b[0]) return true; // the other one is not wholly ahead
    return across || Math.max(0, a[0] - s[1]) < Math.max(1, b[1] - s[1]);
  }
  private static long distance(int[] s, int[] d) {
    long major = Math.max(0, d[0] - s[1]), minor = Math.abs((s[2] + (s[3] - s[2]) / 2) - (d[2] + (d[3] - d[2]) / 2));
    return 13 * major * major + minor * minor;
  }
}
