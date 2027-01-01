package dev.apksim.art;

import java.awt.image.BufferedImage;
import java.nio.file.Path;

/** Exercise the actual resource tables, binary layouts and vector paths in the pinned Fossify APKs. */
public final class ReleaseViewsTest {
  public static void main(String[] args) throws Exception {
    if (args.length == 2 && args[0].equals("--check-frame")) {
      BufferedImage frame = javax.imageio.ImageIO.read(Path.of(args[1]).toFile());
      if (frame == null || frame.getWidth() != 822 || frame.getHeight() != 1782)
        throw new AssertionError("Invalid phone screenshot");
      int first = frame.getRGB(0, 0);
      for (int y = 0; y < frame.getHeight(); y++)
        for (int x = 0; x < frame.getWidth(); x++)
          if (frame.getRGB(x, y) != first) return;
      throw new AssertionError("Blank single-color screenshot");
    }
    for (String path : args) {
      Apk apk = Apk.read(Path.of(path));
      String pkg = apk.manifest().packageName();
      Vm vm = new Vm(apk.files(), pkg);
      vm.resources.configure(Path.of(path), "en-US");
      int layout = vm.resources.identifier("bottom_tablayout_item", "layout", pkg);
      Vm.Obj inflater = Layouts.from(vm, vm.allocate("Landroid/content/Context;"));
      var root = (Vm.Obj) vm.call(inflater, "inflate", "(ILandroid/view/ViewGroup;Z)Landroid/view/View;", layout, null, 0);
      View tab = (View) root.data;
      if (!(tab instanceof Box.Linear box) || box.orientation != 1 || tab.children.size() != 2) throw new AssertionError("tab layout");
      Widget icon = (Widget) tab.children.get(0);
      Text label = (Text) tab.children.get(1);
      if (!icon.role.equals("ImageView") || icon.lp.width != 56 || icon.lp.height != 56 || icon.id <= 0 ||
          !label.role.equals("TextView") || label.getMaxLines() != 1 || label.padTop <= 0)
        throw new AssertionError(pkg + " XML values " + icon.lp.width + " " + label.getMaxLines() + " " + label.padTop);
      for (String name : new String[]{"abc_vector_test", "ic_camera_vector"}) {
        var peer = Drawables.load(vm, vm.resources.identifier(name, "drawable", pkg));
        var pixels = new BufferedImage(64, 64, BufferedImage.TYPE_INT_ARGB);
        var g = pixels.createGraphics();
        try {
          Drawables.render(vm, peer, g, 0, 0, 64, 64, null);
        } finally {
          g.dispose();
        }
        int painted = 0;
        for (int value : pixels.getRGB(0, 0, 64, 64, null, 0, 64)) if ((value >>> 24) != 0) painted++;
        if (painted < 100 || painted == 4096) throw new AssertionError(name + " coverage " + painted);
      }
      System.out.println(pkg + " layout and vector checks passed");
    }
  }
}
