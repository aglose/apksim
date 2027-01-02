import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/** A plugin's annotation may refer to an enum from a sibling DEX or the installed app. */
public class EnumLookupCheck {
  public static void main(String[] args) throws Exception {
    Class<?> classes = Class.forName("dev.apksim.AppClasses");
    var load = classes.getDeclaredMethod("loadedAtRunTime", List.class, ClassLoader.class, boolean.class);
    var lookup = classes.getDeclaredMethod("enumName", String.class, String.class);
    var installed = classes.getDeclaredField("INSTALLED");
    load.setAccessible(true);
    lookup.setAccessible(true);
    installed.setAccessible(true);
    ClassLoader loader = new ClassLoader() {};
    Object plugin = load.invoke(null, List.of(), loader, false);
    Object other = load.invoke(null, List.of(), new ClassLoader() {}, false);
    ByteBuffer dex = ByteBuffer.wrap(Files.readAllBytes(Path.of(args[0])));
    Object owner = load.invoke(null, List.of(dex), loader, false);
    String type = "fixture/Checks$Mode";
    if (!"C20".equals(lookup.invoke(plugin, type, "c"))) throw new AssertionError("sibling");
    if (!"c".equals(lookup.invoke(other, type, "c"))) throw new AssertionError("unrelated loader");
    @SuppressWarnings("unchecked") List<Object> apps = (List<Object>) installed.get(null);
    apps.add(owner);
    if (!"C20".equals(lookup.invoke(other, type, "c"))) throw new AssertionError("installed");
    System.out.println("Enum lookup across loaders passed");
  }
}
