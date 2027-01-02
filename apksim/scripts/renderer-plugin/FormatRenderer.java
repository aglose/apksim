package check;

import android.view.View;
import dev.apksim.plugin.ApksimPlugin;
import dev.apksim.plugin.PluginContext;
import dev.apksim.plugin.WatchFaceRenderer;
import java.io.ByteArrayInputStream;
import javax.xml.parsers.DocumentBuilderFactory;

/** Render the background scene in the Wear fixture's resource-only watch face. */
public final class FormatRenderer implements ApksimPlugin {
  @Override public void onInstall(PluginContext context) {
    context.addWatchFaceRenderer((app, resources) -> {
      byte[] xml = resources.read("res/raw/watchface.xml");
      if (xml == null) return null;
      var factory = DocumentBuilderFactory.newInstance();
      factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
      var scene = factory.newDocumentBuilder().parse(new ByteArrayInputStream(xml)).getElementsByTagName("Scene").item(0);
      int color = Integer.decode(scene.getAttributes().getNamedItem("backgroundColor").getNodeValue()) | 0xff000000;
      View view = new View(app);
      view.setBackgroundColor(color);
      view.setOnClickListener(v -> v.setBackgroundColor(0xff008000));
      return new WatchFaceRenderer.Face() {
        @Override public View view() { return view; }
        @Override public void ambient(boolean enabled) { view.setBackgroundColor(enabled ? 0xff000000 : color); }
      };
    });
  }
}
