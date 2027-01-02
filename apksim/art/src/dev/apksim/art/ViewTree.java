package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;
import java.util.Locale;

/** The {@code viewtree} command: every view of every window, with what decides whether it is seen and touched, as the default engine prints it. */
final class ViewTree {
  static String dump(Framework fw) {
    StringBuilder b = new StringBuilder();
    List<Win> all = fw.windows.all;
    for (int i = 0; i < all.size(); i++) {
      Win w = all.get(i);
      b.append(i == 0 ? "" : " ").append("window ").append(i).append(": ").append(window(w)).append("; ");
      int count = walk(fw, w.root, w, 1, b);
      b.append("  (").append(count).append(count == 1 ? " view); " : " views); ");
    }
    return b.length() == 0 ? "(no windows)" : b.substring(0, b.length() - 2);
  }
  static String window(Win w) {
    return name(w.root) + '@' + w.x + ',' + w.y + ' ' + w.width + 'x' + w.height + (w.focused ? " focused" : "") + (w.visible ? "" : " invisible")
        + (w.owner == null ? "" : " " + w.owner.name() + (w.owner.resumed ? "{resumed}" : w.owner.started ? "{paused}" : "{stopped}"));
  }
  private static int walk(Framework fw, Widget v, Win w, int depth, StringBuilder b) {
    b.append("  ".repeat(depth)).append(name(v));
    if (v.id != -1) b.append(" #").append(id(fw, v.id));
    int[] at = new int[2];
    v.getLocationInWindow(at);
    b.append(" @").append(w.x + at[0]).append(',').append(w.y + at[1]).append(' ').append(v.width).append('x').append(v.height);
    if (v.visibility != 0) b.append(v.visibility == 4 ? " invisible" : " gone");
    if (v.alphaF != 1) b.append(" alpha=").append(number(v.alphaF));
    if (v.tx != 0 || v.ty != 0) b.append(" translate=").append(number(v.tx)).append(',').append(number(v.ty));
    if (v.tz != 0) b.append(" z=").append(number(v.tz));
    if (v.scaleXf != 1 || v.scaleYf != 1) b.append(" scale=").append(number(v.scaleXf)).append(',').append(number(v.scaleYf));
    if (v.rotation != 0) b.append(" rotation=").append(number(v.rotation));
    if (v.hasOnClickListeners()) b.append(" click");
    if (v.isLongClickable()) b.append(" longclick");
    if (v.isFocused()) b.append(" focused");
    b.append("; ");
    int count = 1;
    if (v instanceof Group g) for (Widget c : g.widgets()) count += walk(fw, c, w, depth + 1, b);
    return count;
  }
  private static String id(Framework fw, int id) {
    if (id >>> 24 != 0 && (id & 0xff0000) != 0) try {
      return (String) fw.vm.resources.lookup(null, "getResourceEntryName(I)Ljava/lang/String;", new Object[] {id});
    } catch (Vm.Thrown e) { /* a number that only looks like a resource */ }
    return "0x" + Integer.toHexString(id);
  }
  static String name(Widget v) {
    if (v instanceof PhoneWindow.Decor) return "DecorView";
    Obj peer = (Obj) v.peer;
    String type = peer == null ? v.getClass().getSimpleName() : peer.type.substring(1, peer.type.length() - 1);
    return type.substring(type.lastIndexOf('/') + 1);
  }
  private static String number(float f) { return f == Math.rint(f) ? Integer.toString((int) f) : String.format(Locale.ROOT, "%.2f", f); }
}
