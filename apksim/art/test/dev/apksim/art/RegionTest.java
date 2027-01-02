package dev.apksim.art;

import dev.apksim.art.Vm.Obj;
import java.util.List;

/** android.graphics.Region through each form of its operands. */
public final class RegionTest {
  private static final String REGION = "Landroid/graphics/Region;", OP = "Landroid/graphics/Region$Op;", RECT = "Landroid/graphics/Rect;";

  private static void expect(Object expected, Object actual) {
    if (!expected.equals(actual)) throw new AssertionError("expected " + expected + ", got " + actual);
  }

  public static void main(String[] args) {
    Vm vm = new Vm(List.of(), "fixture");
    vm.framework.launch("Landroid/app/Activity;");
    Obj region = vm.construct(REGION), other = vm.construct(REGION), rect = vm.construct(RECT);
    vm.call(region, "set", "(IIII)Z", 0, 0, 10, 10);
    vm.call(other, "set", "(" + REGION + ")Z", region);
    expect(1, vm.call(region, "op", "(IIII" + OP + ")Z", 0, 0, 5, 10, vm.framework.graphics.constant(OP, "DIFFERENCE")));
    expect(0, vm.call(region, "contains", "(II)Z", 4, 4));
    expect(1, vm.call(region, "contains", "(II)Z", 5, 4));
    expect(1, vm.call(region, "op", "(" + REGION + OP + ")Z", other, vm.framework.graphics.constant(OP, "UNION")));
    expect(1, vm.call(region, "isRect", "()Z"));
    vm.call(region, "translate", "(II)V", 3, 4);
    expect(1, vm.call(region, "getBounds", "(" + RECT + ")Z", rect));
    expect(new java.awt.geom.Rectangle2D.Double(3, 4, 10, 10), Geometry.bounds(rect));
    expect(0, vm.call(region, "op", "(" + RECT + OP + ")Z", rect, vm.framework.graphics.constant(OP, "DIFFERENCE")));
    // Since API 33 any outline clips, a path too: Compose discards a layer's recording when one cannot.
    Obj outline = vm.construct("Landroid/graphics/Outline;"), path = vm.construct("Landroid/graphics/Path;");
    vm.call(path, "addCircle", "(FFFLandroid/graphics/Path$Direction;)V", Float.floatToRawIntBits(5), Float.floatToRawIntBits(5), Float.floatToRawIntBits(5),
        vm.framework.graphics.constant("Landroid/graphics/Path$Direction;", "CW"));
    vm.call(outline, "setPath", "(Landroid/graphics/Path;)V", path);
    expect(1, vm.call(outline, "canClip", "()Z"));
    // A type without equals of its own compares by identity.
    Obj node = vm.construct("Landroid/graphics/RenderNode;", "(Ljava/lang/String;)V", "a");
    Obj shader = vm.construct("Landroid/graphics/RuntimeShader;", "(Ljava/lang/String;)V", "half4 main(float2 p) { return half4(1); }");
    for (Obj o : List.of(node, shader)) {
      expect(1, vm.call(o, "equals", "(Ljava/lang/Object;)Z", o));
      expect(0, vm.call(o, "equals", "(Ljava/lang/Object;)Z", rect));
      vm.call(o, "hashCode", "()I");
    }
    System.out.println("region checks passed");
  }
}
