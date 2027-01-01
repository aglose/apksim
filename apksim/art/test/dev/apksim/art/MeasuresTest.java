package dev.apksim.art;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * What text measures and where its lines break, against the numbers of Android's own text code: expected-text.txt
 * beside the fixture's APK holds the output of its Measures class there.
 */
public final class MeasuresTest {
  private static final Pattern NUMBER = Pattern.compile("-?\\d+(?:\\.\\d+)?");

  public static void main(String[] args) throws Exception {
    Path folder = Path.of("testapks/graphics-fixture"), file = folder.resolve("graphics-fixture.apk");
    var apk = Apk.read(file);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    Map<String, String> actual = new HashMap<>();
    for (String line : ((String) vm.callStatic("Ldev/apksim/graphicsfixture/Measures;", "all", "()Ljava/lang/String;")).split("\n")) {
      int cut = line.indexOf(" = ");
      actual.put(line.substring(0, cut), line.substring(cut + 3));
    }
    List<String> failed = new ArrayList<>();
    int count = 0;
    for (String line : Files.readAllLines(folder.resolve("expected-text.txt"))) {
      if (line.startsWith("#")) continue;
      int cut = line.indexOf(" = ");
      String name = line.substring(0, cut), want = line.substring(cut + 3), got = actual.get(name);
      count++;
      if (got == null || !close(want, got, name.endsWith("width") || name.endsWith("bounds") ? 1.01 : .3)) failed.add(name + "\n  expected " + want + "\n  but was  " + got);
    }
    if (!failed.isEmpty()) throw new AssertionError(failed.size() + " of " + count + " differ:\n" + String.join("\n", failed));
    views();
    System.out.println(count + " text measurements match");
  }

  /** A text view weighs its line breaks as its theme asks, and an edit field fills each line. */
  private static void views() {
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    String context = "Landroid/content/Context;", text = "The converted value is fully customizable and long words like internationalization make uneven lines of text";
    Object themed = vm.construct("Landroid/view/ContextThemeWrapper;", "(" + context + "I)V", vm.allocate(context), 0x01030237); // Theme.Material.Light
    Vm.Obj view = vm.construct("Landroid/widget/TextView;", "(" + context + ")V", themed), field = vm.construct("Landroid/widget/EditText;", "(" + context + ")V", themed);
    if (!vm.call(view, "getBreakStrategy", "()I").equals(1) || !vm.call(field, "getBreakStrategy", "()I").equals(0)) throw new AssertionError("break strategies");
    vm.call(view, "setText", "(Ljava/lang/CharSequence;)V", text);
    Object paint = vm.call(view, "getPaint", "()Landroid/text/TextPaint;");
    boolean differ = false;
    for (int width = 220; width < 700; width += 20) {
      vm.call(view, "measure", "(II)V", 1 << 30 | width, 0);
      String shown = lines(vm, vm.call(view, "getLayout", "()Landroid/text/Layout;"));
      String[] built = new String[2];
      for (int strategy = 0; strategy < 2; strategy++) {
        String type = "Landroid/text/StaticLayout$Builder;";
        Object b = vm.callStatic(type, "obtain", "(Ljava/lang/CharSequence;IILandroid/text/TextPaint;I)" + type, text, 0, text.length(), paint, width);
        vm.call(b, "setBreakStrategy", "(I)" + type, strategy);
        built[strategy] = lines(vm, vm.call(b, "build", "()Landroid/text/StaticLayout;"));
      }
      if (!shown.equals(built[1])) throw new AssertionError("at " + width + ": " + shown + ", not " + built[1]);
      differ |= !built[0].equals(built[1]);
    }
    if (!differ) throw new AssertionError("no width where weighing matters");
  }

  private static String lines(Vm vm, Object layout) {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < (int) vm.call(layout, "getLineCount", "()I"); i++) out.append(vm.call(layout, "getLineEnd", "(I)I", i)).append(' ');
    return out.toString();
  }

  private static boolean close(String want, String got, double tolerance) {
    if (!NUMBER.matcher(want).replaceAll("#").strip().equals(NUMBER.matcher(got).replaceAll("#").strip())) return false;
    Matcher a = NUMBER.matcher(want), b = NUMBER.matcher(got);
    while (a.find() && b.find()) if (Math.abs(Double.parseDouble(a.group()) - Double.parseDouble(b.group())) > tolerance) return false;
    return true;
  }
}
