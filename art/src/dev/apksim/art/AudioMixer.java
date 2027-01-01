package dev.apksim.art;

import dev.apksim.video.AudioTap;
import dev.apksim.video.ContainerReader;
import dev.apksim.video.MacCodecs;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayDeque;
import java.util.Collections;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.concurrent.locks.LockSupport;
import java.util.function.Consumer;

/** Per-guest 48 kHz stereo mixer. Only the guest thread reads extractors (including MediaDataSource callbacks). */
final class AudioMixer {
  private final Set<Voice> playing = Collections.newSetFromMap(new WeakHashMap<>());
  private final boolean audible, enabled;
  private final Framework framework;
  private int nextTrack;
  private boolean running;
  volatile Consumer<short[]> tap;

  static AudioMixer of(Vm vm) { return vm.state(AudioMixer.class, AudioMixer::new); }

  private AudioMixer(Vm vm) {
    framework = vm.framework;
    String mode = vm.framework.context.identity.audio();
    enabled = !mode.equals("off");
    audible = mode.equals("on") && !java.awt.GraphicsEnvironment.isHeadless();
  }

  final class Voice {
    int id = ++nextTrack; // for who listens; a released one never comes back
    boolean once; // one playing of a loaded clip
    final ArrayDeque<short[]> queue = new ArrayDeque<>();
    int channels, loops, rate = 1;
    float left = 1, right = 1, speed = 1;
    double position;
    short[] clip;
    boolean started;
    long since; // when it began to play: a mixer that catches up has none of its sound from before
    MacCodecs decoder;

    void clear() {
      if (decoder != null) decoder.close();
      decoder = null;
      queue.clear();
      clip = null;
      position = 0;
      started = false;
    }

    // Copy each source frame exactly once as the resampler passes it. Keeping its native rate
    // and channels lets clients distinguish concurrent tracks and reconstruct a long write.
    void mix(int[] samples, long micros) {
      int hz = Math.max(1, Math.round(rate * speed));
      ByteBuffer capture = AudioTap.wanted() && hz <= 768000 && channels <= 32
          ? ByteBuffer.allocate((hz / 100 + 2) * channels * 2).order(ByteOrder.nativeOrder()) : null;
      int copied = (int) Math.ceil(position);
      short[] block = queue.peek();
      for (int i = 0; i < samples.length && block != null; i += 2) {
        if (position < block.length / channels) {
          int at = (int) position * channels;
          samples[i] += Math.round(block[at] * left);
          samples[i + 1] += Math.round(block[at + channels - 1] * right);
          position += rate * (double) speed / 48000;
        }
        while (block != null && position >= block.length / channels) {
          if (capture != null) copy(capture, block, copied, block.length / channels);
          position -= block.length / channels;
          queue.remove();
          copied = 0;
          if (loops != 0 && clip != null) {
            if (loops > 0) loops--;
            queue.add(clip);
          }
          block = queue.peek();
        }
      }
      if (capture != null && block != null) copy(capture, block, copied, (int) Math.ceil(position));
      if (capture != null && capture.position() > 0) {
        AudioTap.offer(id, hz, channels, capture.flip(), capture.limit(), 0, micros, !queue.isEmpty());
      }
    }

    private void copy(ByteBuffer out, short[] block, int from, int end) {
      for (int frame = from; frame < end; frame++) {
        for (int c = 0; c < channels; c++) {
          float gain = channels == 1 ? (left + right) / 2 : c == 0 ? left : right;
          out.putShort((short) Math.round(block[frame * channels + c] * gain));
        }
      }
    }
  }

  private void activate(Voice v) {
    v.started = true;
    if (v.queue.isEmpty() || !enabled) return;
    if (playing.add(v)) v.since = System.nanoTime();
    if (running) return;
    running = true;
    Thread worker = new Thread(this::mix, "apksim-audio-mixer");
    worker.setDaemon(true);
    worker.start();
  }

  private void mix() {
    int[] sum = new int[960];
    ByteBuffer pcm = ByteBuffer.allocateDirect(sum.length * 2).order(ByteOrder.LITTLE_ENDIAN);
    try (var speaker = new MacCodecs.Speaker(audible)) {
      long next = System.nanoTime();
      int idle = 0;
      while (true) {
        java.util.Arrays.fill(sum, 0);
        boolean sound = false;
        synchronized (this) {
          if (playing.isEmpty()) {
            if (++idle > 12) return; // let CoreAudio drain its ring
          } else {
            idle = 0;
            // When this block was due: several go out at once after a late wake.
            long micros = System.currentTimeMillis() * 1000L - Math.max(0, System.nanoTime() - next) / 1000;
            long due = next;
            boolean[] mixed = {false};
            playing.removeIf(v -> {
              if (due < v.since) return false;
              mixed[0] = true;
              v.mix(sum, micros);
              if (!v.queue.isEmpty()) return false;
              if (v.once) { AudioTap.released(v.id); v.id = ++nextTrack; }
              return true;
            });
            sound = mixed[0];
          }
        }
        if (sound) {
          pcm.clear();
          for (int value : sum) pcm.putShort((short) Math.max(-32768, Math.min(32767, value)));
          Consumer<short[]> listener = tap;
          if (listener != null) {
            short[] copy = new short[sum.length];
            pcm.duplicate().flip().order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(copy);
            listener.accept(copy);
          }
          speaker.write(pcm);
        }
        // A busy machine wakes this thread late. Make up for it, or sound and the ends of clips fall ever further
        // behind. The speaker's ring holds 100 ms: the ten blocks due from 90 ms ago to now.
        next = Math.max(next + 10_000_000, System.nanoTime() - (audible ? 90_000_000 : 1_000_000_000));
        LockSupport.parkNanos(next - System.nanoTime());
      }
    } finally {
      synchronized (this) {
        running = false;
        if (!playing.isEmpty()) activate(playing.iterator().next());
      }
    }
  }

  private static float number(Object word) {
    float f = Float.intBitsToFloat((int) word);
    return Float.isFinite(f) ? f : 0;
  }

  private static void volume(Voice v, Object left, Object right) {
    v.left = Math.max(0, Math.min(1, number(left)));
    v.right = Math.max(0, Math.min(1, number(right)));
  }

  private static short[] pcm(Object data, int offset, int bytes, int encoding) {
    if (data instanceof short[] s && (encoding == 1 || encoding == 2))
      return java.util.Arrays.copyOfRange(s, offset / 2, (offset + bytes) / 2);
    if (data instanceof float[] f) {
      short[] out = new short[bytes / 4];
      for (int i = 0; i < out.length; i++) out[i] = sample(f[offset / 4 + i]);
      return out;
    }
    ByteBuffer b;
    if (data instanceof short[] s) {
      b = ByteBuffer.allocate(bytes).order(ByteOrder.LITTLE_ENDIAN);
      for (int i = offset; i < offset + bytes; i++) b.put((byte) (s[i / 2] >> ((i & 1) * 8)));
      b.flip();
    } else {
      b = data instanceof byte[] array ? ByteBuffer.wrap(array) : ((ByteBuffer) data).duplicate();
      b.order(ByteOrder.LITTLE_ENDIAN).position(offset);
    }
    int width = switch (encoding) { case 3 -> 1; case 21 -> 3; case 4, 22 -> 4; default -> 2; };
    short[] out = new short[bytes / width];
    for (int i = 0; i < out.length; i++) {
      out[i] = switch (encoding) {
        case 3 -> (short) (((b.get() & 255) - 128) << 8);
        case 4 -> sample(b.getFloat());
        case 21 -> { b.get(); yield b.getShort(); }
        case 22 -> (short) (b.getInt() >> 16);
        default -> b.getShort();
      };
    }
    return out;
  }

  private static short sample(float f) { return (short) Math.round(Math.max(-1, Math.min(1, f)) * 32767); }

  synchronized Object call(String key, Object[] a) {
    Vm.Obj self = (Vm.Obj) a[0];
    if (self.data == null) self.data = new Voice();
    Voice v = (Voice) self.data;
    switch (key.substring(0, key.indexOf('('))) {
      case "write" -> {
        if (!enabled) return null;
        if ((int) a[6] != 0) v.clear();
        v.channels = Math.max(1, (int) a[5]);
        short[] data = pcm(a[1], (int) a[2], (int) a[3], (int) a[4]);
        if (data.length >= v.channels) {
          if ((int) a[6] != 0) v.clip = data;
          v.queue.add(data);
          if (v.started) activate(v);
        }
      }
      case "play" -> {
        v.speed = number(a[1]);
        volume(v, a[2], a[3]);
        if ((int) a[4] >= 0 && v.clip != null) {
          v.queue.clear();
          v.queue.add(v.clip);
          v.position = (int) a[4];
        }
        activate(v);
      }
      case "clear" -> { playing.remove(v); v.clear(); AudioTap.ended(v.id); }
      case "pause" -> { playing.remove(v); v.started = false; AudioTap.ended(v.id); }
      case "resume" -> activate(v);
      // A virtual guest clock can jump directly to completion without advancing host time.
      case "draining" -> { return framework.usesWallClock() && !v.queue.isEmpty() ? 1 : 0; }
      case "finished" -> { return v.queue.isEmpty() ? 1 : 0; }
      case "volume" -> volume(v, a[1], a[2]);
      case "speed" -> v.speed = v.clip == null || v.rate == 1 ? number(a[1]) : Math.max(.5f, Math.min(2, number(a[1])));
      case "loops" -> v.loops = (int) a[1];
      case "stream" -> {
        Voice s = new Voice();
        s.once = true;
        s.channels = v.channels;
        s.rate = v.rate;
        s.clip = v.clip;
        s.queue.add(v.clip);
        s.loops = (int) a[1];
        s.speed = Math.max(.5f, Math.min(2, number(a[2])));
        volume(s, a[3], a[4]);
        activate(s);
        Vm.Obj stream = new Vm.Obj(self.type);
        stream.data = s;
        return stream;
      }
      case "load", "pump" -> {
        boolean load = key.startsWith("load(");
        if (!enabled) return 0;
        try {
          ContainerReader reader = ((MediaSamples) ((Vm.Obj) a[1]).data).reader();
          int pos = load ? 0 : (int) a[2];
          if (load || (int) a[6] != 0) {
            playing.remove(v);
            v.clear();
            if (!open(v, reader, pos)) return 0;
          }
          if (load) {
            int size = 0;
            while (reader.current() >= 0 && size < 524288) {
              short[] data = read(v, reader);
              size += data.length;
              v.queue.add(data);
            }
            if (size == 0) return 0;
            v.clip = new short[size];
            int at = 0;
            for (short[] data : v.queue) {
              System.arraycopy(data, 0, v.clip, at, data.length);
              at += data.length;
            }
            v.queue.clear();
            return 1;
          }
          volume(v, a[4], a[5]);
          v.speed = number(a[3]);
          // Bound read-ahead by the actual queue, not the guest looper's clock. It can
          // jump by seconds while drawing or during a GC. Only a seek discards samples.
          long queued = -(long) v.position;
          for (short[] block : v.queue) queued += block.length / v.channels;
          long target = Math.min(262144L, (long) Math.ceil(1.25 * v.rate * Math.max(1, v.speed)));
          long seekUs = (int) a[6] != 0 ? pos * 1000L : 0;
          while (reader.current() >= 0 && queued < target) {
            long time = reader.time();
            short[] data = read(v, reader);
            int skip = seekUs <= time ? 0 : (int) Math.min(data.length / v.channels,
                (seekUs - time) * v.rate / 1_000_000) * v.channels;
            if (skip < data.length) {
              v.queue.add(skip == 0 ? data : java.util.Arrays.copyOfRange(data, skip, data.length));
              queued += (data.length - skip) / v.channels;
            }
          }
          activate(v);
          return reader.current() >= 0 ? 1 : 0;
        } catch (IOException | IllegalArgumentException | IllegalStateException invalid) {
          v.clear();
          return 0;
        } finally {
          if (load && v.decoder != null) { v.decoder.close(); v.decoder = null; }
        }
      }
      default -> throw new UnsupportedOperationException(key);
    }
    return null;
  }

  private static boolean open(Voice v, ContainerReader reader, int position) {
    for (int i = 0; i < reader.count(); i++) {
      var format = reader.format(i);
      String mime = (String) format.get("mime");
      if (!mime.startsWith("audio/")) continue;
      if (reader.severalStreams(i)) return false;
      v.rate = (int) format.get("sample-rate");
      v.channels = (int) format.get("channel-count");
      if (v.channels < 1 || v.channels > 2 || v.rate <= 0 || v.rate > 768000 || reader.pcmEncoding() == 0) return false;
      if (!mime.equals("audio/raw")) {
        byte[] config = format.get("csd-0") instanceof ByteBuffer b ? b.array() : null;
        int skip = position == 0 && mime.equals("audio/opus") && config != null && config.length >= 12
            ? (config[10] & 255) | (config[11] & 255) << 8 : 0;
        v.decoder = MacCodecs.open(mime, false, 0, 0, 0, 0, 0, 0, 0, v.rate, v.channels, false, config, null, skip, false);
        v.rate = v.decoder.rate;
        v.channels = v.decoder.channels;
      }
      reader.select(i, true);
      reader.seek(position * 1000L, 0);
      return true;
    }
    return false;
  }

  private static short[] read(Voice v, ContainerReader reader) throws IOException {
    long size = reader.size();
    if (size < 0 || size > 1 << 20) throw new IOException("Invalid audio packet");
    byte[] bytes = new byte[(int) size];
    if (reader.read(ByteBuffer.wrap(bytes), 0) != size) throw new IOException("Short audio packet");
    if (v.decoder != null) {
      v.decoder.queue(bytes, reader.time(), 0);
      // The first AAC packet can reveal SBR or parametric stereo after opening or seeking.
      v.rate = v.decoder.rate;
      v.channels = v.decoder.channels;
      var packet = v.decoder.poll();
      bytes = packet == null ? new byte[0] : packet.bytes();
    }
    int left = Math.min(bytes.length, reader.trim() * v.channels * 2);  // only Opus has any, and it is decoded to 16 bits at 48 kHz
    reader.advance();
    return pcm(bytes, 0, bytes.length - left, reader.pcmEncoding());
  }
}
