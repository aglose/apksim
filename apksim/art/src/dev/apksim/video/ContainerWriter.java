package dev.apksim.video;

import java.io.IOException;

/** Write encoded samples directly to the guest's output. No host file or temporary copy. */
public final class ContainerWriter {
  public interface Output extends Mp4Writer.Output {}
  private final Mp4Writer writer;

  public ContainerWriter(Output out, boolean threeGp) { writer = new Mp4Writer(out, threeGp); }

  public int add(String mime, int a, int b, byte[][] csd) {
    if (mime == null || !Mp4Writer.takes(mime) || a <= 0 || b <= 0)
      throw new IllegalArgumentException("Unsupported track or missing dimensions for " + mime);
    boolean video = mime.startsWith("video/");
    writer.tracks.add(new Mp4Writer.Track(mime, video ? a : 0, video ? b : 0, video ? 0 : a, video ? 0 : b, csd));
    return writer.tracks.size() - 1;
  }

  public void start(int orientation, String location) throws IOException {
    writer.rotation = orientation;
    writer.location = location;
    writer.start();
  }

  public void write(int index, byte[] data, long time, int flags) throws IOException {
    Mp4Writer.Track t = writer.tracks.get(index);
    if ((flags & 2) != 0) {
      if (t.csd.length == 0) t.csd = new byte[][] {data};
    } else if (data.length > 0) writer.write(t, data, time, (flags & 1) != 0);
    else if ((flags & 4) != 0) t.endUs = time;
  }

  public void stop() throws IOException {
    if (writer.tracks.stream().allMatch(t -> t.count == 0)) throw new IOException("No samples written");
    writer.stop();
  }
  public void close() throws IOException { writer.close(); }
}
