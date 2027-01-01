import dev.apksim.client.*;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Path;
import java.time.Duration;
import java.util.Arrays;

/** End-to-end client, authenticated control socket and guest MediaPlayer. */
public class ArtAudioCheck {
  private static void check(boolean ok, Object detail) {
    if (!ok) throw new AssertionError(detail);
  }

  public static void main(String[] args) throws Exception {
    for (String mode : new String[]{"mute", "on", "off"}) {
      try (ApksimInstance app = ApksimLaunch.of(Path.of(args[0]), Path.of(args[1]))
          .options("--engine", "art", "--headless", "--audio", mode).start();
           ApksimAudio first = app.audio(); ApksimAudio second = app.audio()) {
        check(first.next(Duration.ZERO) == null, "expected idle");
        String answer = app.command("open apksim://mediaplayer?src=aac-lc.m4a");
        check(!answer.startsWith("error"), answer);
        if (mode.equals("off")) {
          check(first.next(Duration.ofSeconds(2)) == null, "off played sound");
          check(app.command("nodes").contains("completed"), app.command("nodes"));
          continue;
        }
        int frames = 0, peak = 0;
        ApksimSound previous = null;
        for (int i = 1; ; i++) {
          ApksimSound piece = first.next(Duration.ofSeconds(i == 1 ? 10 : 1));
          if (piece == null) break;
          check(piece.number() == i && piece.track() > 0 && piece.rate() == 44100 && piece.channels() == 2, piece);
          if (previous != null) check(previous.track() == piece.track() && !previous.presented().isAfter(piece.presented()), piece);
          check(piece.pcm().length <= 882 * 4, piece);
          if (i == 1) {
            ApksimSound copy = second.next(Duration.ofSeconds(2));
            check(copy != null && Arrays.equals(copy.pcm(), piece.pcm()) && copy.presented().equals(piece.presented()), copy);
            second.close();
            try { second.next(Duration.ZERO); throw new AssertionError("closed listener"); }
            catch (IOException expected) { check(expected.getMessage().contains("closed"), expected); }
            check(app.command("ping").equals("pong"), "control unavailable");
          }
          ByteBuffer pcm = ByteBuffer.wrap(piece.pcm()).order(ByteOrder.LITTLE_ENDIAN);
          while (pcm.hasRemaining()) peak = Math.max(peak, Math.abs((int) pcm.getShort()));
          frames += piece.pcm().length / 4;
          previous = piece;
        }
        check(frames >= 39000 && peak > 500, mode + " frames=" + frames + " peak=" + peak + " " + app.command("nodes"));
        System.out.println(mode + " frames=" + frames + " peak=" + peak);
      }
    }
    System.out.println("ART client audio passed");
  }
}
