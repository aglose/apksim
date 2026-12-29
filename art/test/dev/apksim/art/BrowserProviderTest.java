package dev.apksim.art;

import dev.apksim.net.BrowserJson;
import dev.apksim.webview.BrowserProvider;
import dev.apksim.webview.Mac;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.List;

/** Portable checks. No native adapter, provider discovery, or network required. */
public final class BrowserProviderTest {
  private static void check(boolean ok, String why) {
    if (!ok) throw new AssertionError(why);
  }

  public static void main(String[] args) {
    var spec = new BrowserProvider.PageSpec(320, 480, 2, "test", false);
    check(spec.handledSchemes().isEmpty() && spec.beforePageId() == 0 && spec.profileId() == 0, "fresh page");
    ByteBuffer bgra = ByteBuffer.allocateDirect(4).order(ByteOrder.LITTLE_ENDIAN);
    bgra.putInt(0, 0xff123456);
    var copy = Mac.copyBgra(1, 1, bgra);
    bgra.putInt(0, 0);
    check(copy.getRGB(0, 0) == 0xff123456, "frame still borrows native pixels");
    check(!Mac.loading(), "unused browser is busy");
    Vm vm = new Vm(List.of(), "fixture");
    try (var threads = vm.threads) {
      ArtJsBridge bridge = new ArtJsBridge(vm);
      String name = "test\"\\\n";
      bridge.add(name, vm.allocate("Ljava/lang/Object;"));
      check(bridge.script("prefix:", false) == null, "script on disabled page");
      String script = bridge.script("prefix:", true);
      check(script.contains(BrowserJson.quote(name)) && !script.contains("getClass"), "object escaped and filtered");
      String call = "{\"l\":2,\"o\":" + BrowserJson.quote(name) + ",\"m\":\"getClass\",\"a\":[]}";
      check(bridge.call(call).contains("Method not found"), "unannotated method exposed");
      bridge.remove(name);
      check(bridge.call(call).contains("Method not found"), "removal affected current document");
      check(bridge.script("prefix:", true) == null, "removed object survived reload");
      check(bridge.call(call).contains("gone"), "previous document still callable");
      check(bridge.call("{").contains("Invalid"), "bad prompt accepted");
    }
    System.out.println("BrowserProviderTest passed");
  }
}
