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
  private GuestSurface.FrameSink inputSink;
  private boolean persistentInput;
  private volatile Vm.Obj callbackHandler;
  private volatile boolean suspended;
  private volatile boolean timeAnchor;
  private volatile long startNanoTime, startElapsedNanos, elapsedHostNanos, elapsedGuestNanos, lastFrameNanos = Long.MIN_VALUE;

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
    // Opus and the portable AVC encoder reserve their slots at open, even before the first packet.
    if (session != null && (mime.equals("audio/opus") || session.helper())) {
      session.close();
      session = null;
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
    if (input != null) {
      if (persistentInput) input.detach(inputSink);
      else input.follow(0, 0);
      input = null;
      inputSink = null;
      persistentInput = false;
    }
    suspended = false;
    timeAnchor = false;
    lastFrameNanos = Long.MIN_VALUE;
  }

  private GuestSurface.FrameSink makeSink(Vm.Obj codec) {
    MediaCodecPeer owner = this;
    return (frame, time) -> {
      if (owner.suspended) return;
      long adjusted = time;
      if (owner.timeAnchor) {
        boolean useNanos = Math.abs(time - System.nanoTime()) < Math.abs(time - vm.framework.nowNanos());
        long since = time - (useNanos ? owner.startNanoTime : owner.startElapsedNanos);
        if (since < 0) return;
        adjusted = (useNanos ? owner.elapsedHostNanos : owner.elapsedGuestNanos) + since;
        if (owner.lastFrameNanos != Long.MIN_VALUE && adjusted <= owner.lastFrameNanos) {
          adjusted = owner.lastFrameNanos + 1_000_000L;
        }
        owner.lastFrameNanos = adjusted;
      }
      MacCodecs s = owner.session;
      if (s == null) return;
      s.surface(frame, adjusted);
      Vm.Obj h = owner.callbackHandler;
      if (h != null) {
        vm.framework.loopers.post(h, Loopers.task(() -> {
          if (codec.data == owner) vm.call(codec, "onNativeOutput", "()V");
        }), 0);
      }
    };
  }

  static Object call(Vm vm, String key, Object[] a) {
    try {
      if (key.startsWith("backend(")) {
        String mime = (String) Interpreter.identity(a[0]);
        boolean encoder = (int) a[1] != 0;
        if (mime != null && mime.startsWith("audio/") && "off".equals(vm.framework.context.identity.audio())) return 0;
        // Both 2 and 3 use a host session. The portable AVC encoder (3) runs in software.
        if (MacCodecs.supported(mime, encoder))
          return encoder && "video/avc".equals(mime) && !MacCodecs.nativeAvcEncoder() ? 3 : 2;
        return !encoder && ("video/avc".equals(mime) || "video/hevc".equals(mime)) && FrameReader.available() ? 1 : 0;
      }
      if (key.startsWith("decode("))
        return FrameReader.group((int) a[0] != 0, (byte[]) a[1], (int) a[2], (int) a[3], (int) a[4], (int) a[5]);
      if (key.equals("renderFrame(Landroid/view/Surface;[IIIIJ)Z"))
        return a[0] instanceof Vm.Obj o && o.data instanceof GuestSurface target
            && target.video((int[]) a[1], (int) a[2], (int) a[3], (int) a[4], (long) a[5]) ? 1 : 0;
      if (key.equals("persistentInputSurface()Landroid/view/Surface;"))
        return GuestSurface.persistent(vm).surface;
      if (key.equals("isPersistentSurface(Landroid/view/Surface;)Z"))
        return (a[0] instanceof Vm.Obj o && o.data instanceof GuestSurface gs && gs.isPersistent() && gs.valid()) ? 1 : 0;
      Vm.Obj self = (Vm.Obj) a[0];
      MediaCodecPeer peer = (MediaCodecPeer) self.data;
      String method = key.substring(0, key.indexOf('('));
      MacCodecs current = peer == null ? null : peer.session;
      if (current == null && !method.equals("open") && !method.equals("dispose") && !method.equals("hasSession"))
        throw new IllegalStateException("Codec session unavailable");
      switch (method) {
        case "open" -> {
          if (peer == null) peer = new MediaCodecPeer(vm, a[1]);
          peer.open((String) Interpreter.identity(a[2]), (int) a[3] != 0, (int) a[4], self.data != null);
          self.data = peer;
        }
        case "dispose" -> { if (peer != null) peer.close(); self.data = null; }
        case "hasSession" -> { return current != null ? 1 : 0; }
        case "room" -> { return current.room() ? 1 : 0; }
        case "submit" -> current.queue((byte[]) a[1], (long) a[2], (int) a[4]);
        case "parameters" -> current.parameters((int) a[1] != 0, (int) a[2]);
        case "config" -> { return current.config((int) a[1]); }
        case "sampleRate" -> { return current.rate; }
        case "channelCount" -> { return current.channels; }
        case "receive" -> {
          var packet = current.poll((long) a[2]);
          if (packet == null) return null;
          long[] info = (long[]) a[1];
          info[0] = packet.time();
          info[1] = packet.flags();
          return packet.bytes() == null ? packet.pixels() : packet.bytes();
        }
        case "callbackTarget" -> { if (peer != null) peer.callbackHandler = a[1] instanceof Vm.Obj h ? h : null; }
        case "inputFilter" -> {
          if (peer != null) {
            peer.suspended = (int) a[1] != 0;
            long startNano = (long) a[2];
            long startElapsed = (long) a[4];
            long elapsedHost = (long) a[6];
            long elapsedGuest = (long) a[8];
            peer.timeAnchor = startNano > 0;
            peer.startNanoTime = startNano;
            peer.startElapsedNanos = startElapsed;
            peer.elapsedHostNanos = elapsedHost;
            peer.elapsedGuestNanos = elapsedGuest;
            if (elapsedHost == 0L && elapsedGuest == 0L) peer.lastFrameNanos = Long.MIN_VALUE;
          }
        }
        case "inputSurface" -> {
          GuestSurface.FrameSink sink = peer.makeSink(self);
          peer.inputSink = sink;
          peer.persistentInput = false;
          peer.input = new GuestSurface(vm, peer.number("width", 0), peer.number("height", 0),
              GuestSurface.ConsumerType.ENCODER, sink);
          return peer.input.surface;
        }
        case "attachInputSurface" -> {
          if (!(a[1] instanceof Vm.Obj surfObj) || !(surfObj.data instanceof GuestSurface gs)
              || !gs.isPersistent() || !gs.valid())
            throw new IllegalArgumentException("Surface is not a valid persistent input surface");
          GuestSurface.FrameSink sink = peer.makeSink(self);
          gs.attach(peer.number("width", 0), peer.number("height", 0), sink);
          peer.input = gs;
          peer.inputSink = sink;
          peer.persistentInput = true;
        }
        default -> throw new UnsupportedOperationException("MediaCodec." + key);
      }
      return null;
    } catch (IOException e) { throw new Vm.Thrown(new IllegalStateException("Video decode failed", e)); }
    catch (IllegalStateException | IllegalArgumentException e) { throw new Vm.Thrown(e); }
  }
}
