package dev.apksim.video;

import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;
import javax.sound.sampled.AudioFormat;
import javax.sound.sampled.SourceDataLine;

/** Exercise the Windows sink on headless CI without opening a sound device. */
public final class SpeakerTest {
  public static void check() throws Exception {
    List<String> calls = new ArrayList<>();
    int[] space = {0};
    SourceDataLine line = (SourceDataLine) Proxy.newProxyInstance(SpeakerTest.class.getClassLoader(),
        new Class<?>[]{SourceDataLine.class}, (self, method, args) -> {
          calls.add(method.getName());
          switch (method.getName()) {
            case "open" -> {
              if (!((AudioFormat) args[0]).matches(new AudioFormat(48000, 16, 2, true, false))
                  || (int) args[1] != 19200) throw new AssertionError();
            }
            case "available" -> {
              if (space[0] < 0) throw new IllegalStateException("device removed");
              return space[0];
            }
            case "write" -> {
              if ((int) args[2] != 4 || ((byte[]) args[0])[3] != 42) throw new AssertionError();
              return 4;
            }
          }
          return null;
        });
    ByteBuffer pcm = ByteBuffer.allocateDirect(1920).putInt(42).putInt(1);
    try (var speaker = new MacCodecs.Speaker(false)) {
      speaker.open(line);
      for (int room : new int[]{0, 6, -1, 8}) {
        space[0] = room;
        speaker.write(pcm);
      }
    }
    if (pcm.position() != 8 || !calls.equals(List.of("open", "start", "available", "available", "write", "available", "close")))
      throw new AssertionError(calls);
  }
}
