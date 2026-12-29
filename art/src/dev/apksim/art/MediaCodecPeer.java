package dev.apksim.art;

import dev.apksim.video.FrameReader;
import dev.apksim.video.MacCodecs;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/** One native codec per kit object. The guest owns the buffer indices, the host owns the session. */
final class MediaCodecPeer {
  private final Vm vm;
  private final Object format;
  private volatile MacCodecs session;
  private GuestSurface input;
  private volatile Vm.Obj callbackHandler;

  private MediaCodecPeer(Vm vm, Object format) {
    this.vm = vm;
    this.format = format;
  }

  private int number(String key, int fallback) {
    Object raw = Interpreter.identity(vm.call(format, "getNumber", "(Ljava/lang/String;)Ljava/lang/Number;", key));
    return raw instanceof Number n ? n.intValue() : fallback;
  }

  private double numberDouble(String key, double fallback) {
    Object raw = Interpreter.identity(vm.call(format, "getNumber", "(Ljava/lang/String;)Ljava/lang/Number;", key));
    return raw instanceof Number n ? n.doubleValue() : fallback;
  }

  private byte[] bytes(String key) {
    Object raw = Interpreter.identity(vm.call(format, "getByteBuffer", "(Ljava/lang/String;)Ljava/nio/ByteBuffer;", key));
    if (!(raw instanceof ByteBuffer b)) return null;
    if (b.remaining() > 2 << 20) throw new IllegalArgumentException("Codec configuration too large");
    byte[] data = new byte[b.remaining()];
    b.duplicate().get(data);
    return data;
  }

  private void open(String mime, boolean encoder, int color, boolean flushing) {
    byte[] header = bytes("csd-0");
    int skip = 0;
    if (mime.equals("audio/opus")) {
      byte[] delay = bytes(flushing ? "csd-2" : "csd-1");
      if (delay != null && delay.length == 8) {
        long ns = ByteBuffer.wrap(delay).order(ByteOrder.LITTLE_ENDIAN).getLong();
        skip = (int) (Math.min(10_000_000_000L, Math.max(0, ns)) * 48 / 1_000_000);
      } else if (flushing) skip = 3840;
      else if (header != null && header.length >= 12) skip = (header[10] & 255) | (header[11] & 255) << 8;
    }
    int fps = Math.max(1, (int) Math.round(numberDouble("frame-rate", 30.0)));
    double interval = numberDouble("i-frame-interval", 1.0);
    int keyEvery = interval < 0 ? -1 : Math.max(1, (int) Math.round(interval * fps));
    MacCodecs next = MacCodecs.open(mime, encoder, number("width", 0), number("height", 0),
        number("bitrate", mime.startsWith("audio/") ? 128000 : 1000000), fps,
        keyEvery, number("profile", 0), color,
        number("sample-rate", 0), number("channel-count", 0), number("pcm-encoding", 2) == 4,
        header, bytes("csd-1"), skip, number("bitrate-mode", 1) == 2);
    if (session != null) session.close();
    session = next;
  }

  private void close() {
    if (session != null) session.close();
    if (input != null) input.follow(0, 0);
  }

  static Object call(Vm vm, String key, Object[] a) {
    try {
      if (key.startsWith("backend(")) {
        String mime = (String) Interpreter.identity(a[0]);
        boolean encoder = (int) a[1] != 0;
        if (MacCodecs.supported(mime, encoder)) return 2;
        return !encoder && ("video/avc".equals(mime) || "video/hevc".equals(mime)) && FrameReader.available() ? 1 : 0;
      }
      if (key.startsWith("decode("))
        return FrameReader.group((int) a[0] != 0, (byte[]) a[1], (int) a[2], (int) a[3], (int) a[4], (int) a[5]);
      Vm.Obj self = (Vm.Obj) a[0];
      MediaCodecPeer peer = (MediaCodecPeer) self.data;
      switch (key.substring(0, key.indexOf('('))) {
        case "open" -> {
          if (peer == null) peer = new MediaCodecPeer(vm, a[1]);
          peer.open((String) Interpreter.identity(a[2]), (int) a[3] != 0, (int) a[4], self.data != null);
          self.data = peer;
        }
        case "dispose" -> { if (peer != null) peer.close(); self.data = null; }
        case "room" -> { return peer.session.room() ? 1 : 0; }
        case "submit" -> peer.session.queue((byte[]) a[1], (long) a[2], (int) a[4]);
        case "parameters" -> peer.session.parameters((int) a[1] != 0, (int) a[2]);
        case "config" -> { return peer.session.config((int) a[1]); }
        case "sampleRate" -> { return peer.session.rate; }
        case "channelCount" -> { return peer.session.channels; }
        case "receive" -> {
          var packet = peer.session.poll((long) a[2]);
          if (packet == null) return null;
          long[] info = (long[]) a[1];
          info[0] = packet.time();
          info[1] = packet.flags();
          return packet.bytes() == null ? packet.pixels() : packet.bytes();
        }
        case "callbackTarget" -> { if (peer != null) peer.callbackHandler = a[1] instanceof Vm.Obj h ? h : null; }
        case "inputSurface" -> {
          MediaCodecPeer owner = peer;
          Vm.Obj codec = self;
          peer.input = new GuestSurface(vm, peer.number("width", 0), peer.number("height", 0),
              GuestSurface.ConsumerType.ENCODER, (frame, time) -> {
                owner.session.surface(frame, time);
                Vm.Obj h = owner.callbackHandler;
                if (h != null) {
                  vm.framework.loopers.post(h, Loopers.task(() -> {
                    if (codec.data == owner) vm.call(codec, "onNativeOutput", "()V");
                  }), 0);
                }
              });
          return peer.input.surface;
        }
        default -> throw new UnsupportedOperationException("MediaCodec." + key);
      }
      return null;
    } catch (IOException e) { throw new Vm.Thrown(new IllegalStateException("Video decode failed", e)); }
    catch (IllegalStateException | IllegalArgumentException e) { throw new Vm.Thrown(e); }
  }
}
