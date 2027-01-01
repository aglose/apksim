package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;

/** Loads, draws, copies and changes every drawable that apps can name in the platform. */
public final class PlatformDrawablesTest {
  private static final String DRAWABLE = "Landroid/graphics/drawable/Drawable;", CONTEXT = "Landroid/content/Context;";
  private static final int SIZE = 96;

  public static void main(String[] args) throws Exception {
    Path file = Path.of("testapks/graphics-fixture/graphics-fixture.apk");
    var apk = Apk.read(file);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.resources.configure(file, "en-US");
    vm.framework.manifest = apk.manifest();
    vm.framework.launch("Landroid/app/Activity;");
    Obj context = vm.construct("Landroid/view/ContextThemeWrapper;", "(" + CONTEXT + "I)V", vm.allocate(CONTEXT), 0x01030237); // Theme.Material.Light
    Obj resources = (Obj) vm.call(context, "getResources", "()Landroid/content/res/Resources;");
    Obj bitmap = (Obj) vm.callStatic("Landroid/graphics/Bitmap;", "createBitmap", "(IILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;", SIZE, SIZE,
        vm.framework.graphics.constant("Landroid/graphics/Bitmap$Config;", "ARGB_8888"));
    Obj canvas = vm.construct("Landroid/graphics/Canvas;", "(Landroid/graphics/Bitmap;)V", bitmap);
    Map<String, String> failed = new TreeMap<>();
    int all = 0, shown = 0;
    for (String type : List.of("drawable", "mipmap")) for (var field : constants(type).entrySet()) {
      int id = field.getValue();
      all++;
      try {
        Obj d = (Obj) vm.call(context, "getDrawable", "(I)" + DRAWABLE, id);
        vm.call(bitmap, "eraseColor", "(I)V", 0);
        for (Obj each : new Obj[]{d, (Obj) vm.call(vm.call(d, "getConstantState", "()Landroid/graphics/drawable/Drawable$ConstantState;"), "newDrawable", "()" + DRAWABLE)}) {
          vm.call(each, "setBounds", "(IIII)V", 0, 0, SIZE, SIZE);
          vm.call(each, "setLevel", "(I)Z", 6000);
          vm.call(each, "draw", "(Landroid/graphics/Canvas;)V", canvas);
          vm.call(each, "setState", "([I)Z", new int[]{0x010100a7, 0x0101009e}); // pressed and enabled
          vm.call(each, "draw", "(Landroid/graphics/Canvas;)V", canvas);
          vm.call(each, "getIntrinsicWidth", "()I");
        }
        int[] pixels = new int[SIZE * SIZE];
        vm.call(bitmap, "getPixels", "([IIIIIII)V", pixels, 0, SIZE, 0, 0, SIZE, SIZE);
        for (int p : pixels) if (p != 0) { shown++; break; }
      } catch (RuntimeException e) { failed.put(type + "/" + field.getKey(), String.valueOf(e)); }
    }
    if (!failed.isEmpty()) throw new AssertionError(failed.size() + " of " + all + " fail: " + failed);
    if (all < 150 || shown < all * 9 / 10) throw new AssertionError(shown + " of " + all + " show something");
    Obj spinner = (Obj) vm.call(vm.construct("Landroid/widget/ProgressBar;", "(" + CONTEXT + ")V", context), "getIndeterminateDrawable", "()" + DRAWABLE);
    if (!vm.isInstance(spinner, "Landroid/graphics/drawable/Animatable;")) throw new AssertionError("a spinner cannot turn");
    vm.call(spinner, "start", "()V");
    if ((int) vm.call(spinner, "isRunning", "()Z") == 0) throw new AssertionError("the spinner stands still");
    // A command without numbers, as some tools write at the end of a path, draws nothing.
    if (!VectorPath.parse("M0 0h9v9h-9c").getBounds().equals(new java.awt.Rectangle(0, 0, 9, 9))) throw new AssertionError("trailing command");
    System.out.println(all + " platform drawables draw");
  }

  /** The constants of android.R.TYPE. */
  private static Map<String, Integer> constants(String type) {
    Map<String, Integer> all = new TreeMap<>();
    for (var m : Members.of("Landroid/R$" + type + ";")) if (m.type().equals("I")) all.put(m.name(), (Integer) Members.value(m));
    return all;
  }
}
