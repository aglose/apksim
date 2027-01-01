package dev.apksim;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;
import java.util.zip.DataFormatException;
import java.util.zip.Inflater;

/**
 * An APK's baseline profile ({@code assets/dexopt/baseline.prof}): the classes and methods an app's startup and first
 * screens use, which release builds made with the Android Gradle plugin ship for ART to compile ahead of time
 * (androidx.profileinstaller). A launch with no load hints of its own (ClassCache) translates them on its speculation
 * threads ({@link AppClasses}). Only ART's binary format V010_P is read, the one the plugin writes; anything else, or a
 * file that does not parse, gives nothing.
 *
 * <p>Format (androidx.profileinstaller ProfileTranscoder, little-endian): {@code pro\0}, {@code 010\0}, u8 DEX count,
 * u32 uncompressed size, u32 compressed size, then a zlib body: for each DEX file a header (u16 key size, u16 class
 * count, u32 hot-method region size, u32 the DEX file's zip CRC, u32 method count) followed by its key
 * ({@code classes2.dex}); then for each, in the same order, its hot-method region (u16 index deltas, each with u16
 * inline caches the plugin leaves empty), its classes (u16 type index deltas) and a bitmap of two bits a method:
 * startup ({@code i}) and post-startup ({@code i + method count}).
 */
final class BaselineProfile {
  static final String ENTRY = "assets/dexopt/baseline.prof";
  /** Larger files are ignored: the large R8 app's is 21 KB (zlib) for 5,800 classes. */
  static final int MAX_BYTES = 16 << 20;
  private static final int MAX_BODY = 16 << 20;

  private BaselineProfile() {}

  /**
   * One DEX file's part: its key ({@code classes.dex}), its checksum (as ART keeps it for a DEX file in an APK: the zip
   * entry's CRC-32, not the DEX header's), classes (type indices) and startup methods (method indices).
   */
  record Dex(String name, int checksum, int[] classTypes, int[] startupMethods) {}

  static List<Dex> parse(byte[] file) throws IOException {
    ByteBuffer b = ByteBuffer.wrap(file).order(ByteOrder.LITTLE_ENDIAN);
    if (file.length < 17 || b.getInt(0) != 0x006f7270 || b.getInt(4) != 0x00303130) {
      throw new IOException("not a V010_P profile");
    }
    int dexCount = b.get(8) & 0xff;
    long size = b.getInt(9) & 0xffffffffL;
    long compressed = b.getInt(13) & 0xffffffffL;
    if (size > MAX_BODY || compressed > file.length - 17) throw new IOException("bad profile sizes");
    byte[] body = new byte[(int) size];
    Inflater inf = new Inflater();
    try {
      inf.setInput(file, 17, (int) compressed);
      int n = 0;
      while (n < body.length) {
        int r = inf.inflate(body, n, body.length - n);
        if (r == 0 && (inf.finished() || inf.needsInput() || inf.needsDictionary())) break;
        n += r;
      }
      if (n != body.length) throw new IOException("truncated profile");
    } catch (DataFormatException e) {
      throw new IOException("bad profile body", e);
    } finally {
      inf.end();
    }
    ByteBuffer d = ByteBuffer.wrap(body).order(ByteOrder.LITTLE_ENDIAN);
    String[] names = new String[dexCount];
    int[] classCounts = new int[dexCount], hotSizes = new int[dexCount], checksums = new int[dexCount], methods = new int[dexCount];
    for (int i = 0; i < dexCount; i++) {
      int keySize = d.getShort() & 0xffff;
      classCounts[i] = d.getShort() & 0xffff;
      long hot = d.getInt() & 0xffffffffL;
      checksums[i] = d.getInt();
      long count = d.getInt() & 0xffffffffL;
      // A DEX file has at most 65,536 methods (16-bit indices), as the profile's own deltas assume.
      if (hot > body.length || count > 65536) throw new IOException("bad profile header");
      hotSizes[i] = (int) hot;
      methods[i] = (int) count;
      byte[] key = new byte[keySize];
      d.get(key);
      String k = new String(key, java.nio.charset.StandardCharsets.UTF_8);
      // "classes2.dex", or "base.apk!classes2.dex" as profileinstaller writes it for a device.
      names[i] = k.substring(Math.max(k.lastIndexOf('!'), k.lastIndexOf(':')) + 1);
    }
    List<Dex> out = new ArrayList<>(dexCount);
    for (int i = 0; i < dexCount; i++) {
      d.position(d.position() + hotSizes[i]);  // hot methods: not used here
      int[] classes = new int[classCounts[i]];
      int last = 0;
      for (int k = 0; k < classes.length; k++) {
        last += d.getShort() & 0xffff;
        classes[k] = last;
      }
      int bits = methods[i];
      int bitmap = (2 * bits + 7) / 8;
      int at = d.position();
      if (bitmap > d.remaining()) throw new IOException("truncated profile bitmap");
      int startupCount = 0;
      for (int m = 0; m < bits; m++) if ((body[at + (m >>> 3)] & (1 << (m & 7))) != 0) startupCount++;
      int[] startup = new int[startupCount];
      for (int m = 0, s = 0; m < bits; m++) if ((body[at + (m >>> 3)] & (1 << (m & 7))) != 0) startup[s++] = m;
      d.position(at + bitmap);
      out.add(new Dex(names[i], checksums[i], classes, startup));
    }
    return out;
  }
}
