import dev.apksim.client.ApksimExit;
import dev.apksim.client.ApksimInstance;
import dev.apksim.client.ApksimLaunch;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.nio.file.Path;
import java.util.concurrent.TimeUnit;
import javax.imageio.ImageIO;

/** {@code client-check.sh --jar}: the least a project does with a release's jar. Arguments: LAUNCHER APK. */
public class ReleaseJarCheck {
  public static void main(String[] args) throws Exception {
    ApksimInstance app = ApksimLaunch.of(Path.of(args[0]), Path.of(args[1]))
        .options("--headless", "--no-network")
        .output(System.err::println)
        .start();
    BufferedImage picture;
    try (app) {
      app.run("settle");
      picture = ImageIO.read(new ByteArrayInputStream(app.screenshot()));
    }
    ApksimExit exit = app.onExit().get(30, TimeUnit.SECONDS);
    if (picture == null || picture.getWidth() < 100) throw new AssertionError("no screenshot: " + picture);
    if (exit.status() != 0) throw new AssertionError("did not quit cleanly: " + exit);
    System.out.println("release jar: a " + picture.getWidth() + "x" + picture.getHeight() + " screenshot, then " + exit);
  }
}
