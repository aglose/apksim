package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.Arrays;
import java.util.List;

/** Lists of colours read as one colour, and groups that take the states of their children. */
public final class StatesTest {
  private static final String CONTEXT = "Landroid/content/Context;", VIEW = "Landroid/view/View;";
  private static final int FOCUSED = 0x0101009c, SELECTED = 0x010100a1, PRESSED = 0x010100a7;
  private static Vm vm;

  private static void expect(Object expected, Object actual) {
    if (!java.util.Objects.equals(expected, actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  private static Obj view(String type, Object context) { return vm.construct(type, "(" + CONTEXT + ")V", context); }
  private static void add(Obj group, Obj child) { vm.call(group, "addView", "(" + VIEW + ")V", child); }
  private static boolean in(Obj view, int state) {
    return Arrays.stream((int[]) vm.call(view, "getDrawableState", "()[I")).anyMatch(s -> s == state);
  }

  private static void colors(Object activity) {
    Object themed = vm.construct("Landroid/view/ContextThemeWrapper;", "(" + CONTEXT + "I)V", activity, 0x01030237); // Theme.Material.Light
    int textColorPrimary = 0x01010036, layoutWidth = 0x010100f4, textSize = 0x01010095;
    Object array = vm.call(themed, "obtainStyledAttributes", "([I)" + Themes.ARRAY, new int[]{textColorPrimary, layoutWidth});
    expect(3, vm.call(array, "getType", "(I)I", 0)); // a file: a list by state
    Object list = vm.call(array, "getColorStateList", "(I)" + Colors.LIST, 0);
    int color = (int) vm.call(list, "getDefaultColor", "()I");
    expect(color, vm.call(array, "getColor", "(II)I", 0, 0x12345678));
    expect(0x12345678, vm.call(array, "getColor", "(II)I", 1, 0x12345678)); // not in the theme
    int id = (int) vm.call(array, "getResourceId", "(II)I", 0, 0);
    expect(color, vm.call(themed, "getColor", "(I)I", id));
    Object resources = vm.call(themed, "getResources", "()Landroid/content/res/Resources;"), theme = vm.call(themed, "getTheme", "()" + Themes.THEME);
    expect(color, vm.call(resources, "getColor", "(I" + Themes.THEME + ")I", id, theme));
    // A size is no colour, and says so.
    Object sizes = vm.call(themed, "obtainStyledAttributes", "(I[I)" + Themes.ARRAY, 0x01030046, new int[]{textSize}); // TextAppearance.Small
    expect(5, vm.call(sizes, "getType", "(I)I", 0));
    try { vm.call(sizes, "getColor", "(II)I", 0, 0); }
    catch (Vm.Thrown e) {
      if (e.value instanceof UnsupportedOperationException) return;
      throw e;
    }
    throw new AssertionError("a size was read as a colour");
  }

  private static void children(Object activity) {
    Obj root = view("Landroid/widget/LinearLayout;", activity), other = view("Landroid/widget/EditText;", activity);
    Obj outer = view("Landroid/widget/LinearLayout;", activity), frame = view("Landroid/widget/FrameLayout;", activity);
    Obj field = view("Landroid/widget/EditText;", activity);
    add(root, other); add(root, outer); add(outer, frame); add(frame, field);
    // The background of the outer group follows the field two levels down.
    Obj background = vm.construct("Landroid/graphics/drawable/StateListDrawable;");
    Obj plain = vm.construct("Landroid/graphics/drawable/ColorDrawable;", "(I)V", 0xff111111), lit = vm.construct("Landroid/graphics/drawable/ColorDrawable;", "(I)V", 0xff00ff00);
    vm.call(background, "addState", "([ILandroid/graphics/drawable/Drawable;)V", new int[]{FOCUSED}, lit);
    vm.call(background, "addState", "([ILandroid/graphics/drawable/Drawable;)V", new int[0], plain);
    vm.call(outer, "setBackground", "(Landroid/graphics/drawable/Drawable;)V", background);
    vm.call(activity, "setContentView", "(" + VIEW + ")V", root);
    vm.framework.tick();
    vm.call(other, "requestFocus", "()Z");
    vm.call(field, "requestFocus", "()Z");
    expect(false, in(outer, FOCUSED)); // a plain group keeps its own states
    vm.call(other, "requestFocus", "()Z");
    for (Obj group : List.of(frame, outer)) vm.call(group, "setAddStatesFromChildren", "(Z)V", 1);
    expect(false, in(outer, FOCUSED));
    expect(plain, vm.call(background, "getCurrent", "()Landroid/graphics/drawable/Drawable;"));
    vm.call(field, "requestFocus", "()Z");
    expect(true, in(frame, FOCUSED));
    expect(true, in(outer, FOCUSED));
    expect(lit, vm.call(background, "getCurrent", "()Landroid/graphics/drawable/Drawable;"));
    vm.call(field, "setSelected", "(Z)V", 1);
    expect(true, in(outer, SELECTED) && in(outer, FOCUSED));
    vm.call(outer, "setPressed", "(Z)V", 1);
    expect(true, in(outer, PRESSED));
    vm.call(outer, "setPressed", "(Z)V", 0);
    vm.call(other, "requestFocus", "()Z");
    expect(false, in(outer, FOCUSED));
    expect(plain, vm.call(background, "getCurrent", "()Landroid/graphics/drawable/Drawable;"));
    // States go one way only: up, or down.
    Obj copy = view("Landroid/widget/TextView;", activity);
    vm.call(copy, "setDuplicateParentStateEnabled", "(Z)V", 1);
    try { add(frame, copy); }
    catch (Vm.Thrown e) {
      if (e.value instanceof IllegalStateException) return;
      throw e;
    }
    throw new AssertionError("a child copies the states its parent takes from it");
  }

  public static void main(String[] args) {
    vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    Object activity = vm.framework.stack.element().activity;
    colors(activity);
    children(activity);
    System.out.println("colours by state and states from children match");
  }
}
