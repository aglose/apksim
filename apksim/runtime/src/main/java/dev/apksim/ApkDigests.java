package dev.apksim;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Arrays;
import java.util.Map;
import java.util.TreeMap;

/**
 * What PackageManager.requestChecksums tells of an APK, as the system's ApkChecksums finds it: the digest its v2 or v3 signature
 * states, and those that were asked for. The types are those of android.content.pm.Checksum. An installer's own
 * checksums and the root hash of fs-verity, which the kernel keeps, are not there for an app that adb installed.
 */
public final class ApkDigests {
  private static final int MERKLE_4K = 1, CHUNKS_SHA256 = 0x20, CHUNKS_SHA512 = 0x40;
  private static final Map<Integer, String> WHOLE = Map.of(2, "MD5", 4, "SHA-1", 8, "SHA-256", 0x10, "SHA-512");
  private static final int V2 = 0x7109871a, V3 = 0xf05368c0, V31 = 0x1b93ad61;
  private static final int PAGE = 4096, CHUNK = 1 << 20;

  private ApkDigests() {}

  /** By type, in order. {@code sdk} chooses among the signers of a v3 signature. */
  public static Map<Integer, byte[]> of(Path apk, int required, int sdk) throws IOException {
    Map<Integer, byte[]> found = new TreeMap<>();
    try (RandomAccessFile file = new RandomAccessFile(apk.toFile(), "r")) {
      Block block = Block.of(file);
      if (block != null) block.stated(found, sdk);
      if ((required & MERKLE_4K) != 0) found.put(MERKLE_4K, verity(apk));
      for (var whole : WHOLE.entrySet()) {
        if ((required & whole.getKey()) != 0) found.put(whole.getKey(), whole(apk, digest(whole.getValue())));
      }
      for (int type : new int[] {CHUNKS_SHA256, CHUNKS_SHA512}) {
        if ((required & type) != 0 && !found.containsKey(type) && block != null) {
          found.put(type, block.chunks(file, type == CHUNKS_SHA256 ? "SHA-256" : "SHA-512"));
        }
      }
    }
    return found;
  }

  private static MessageDigest digest(String name) {
    try {
      return MessageDigest.getInstance(name);
    } catch (NoSuchAlgorithmException e) {
      throw new IllegalStateException(e); // every JDK has these
    }
  }

  private static byte[] whole(Path apk, MessageDigest digest) throws IOException {
    try (InputStream in = Files.newInputStream(apk)) {
      byte[] buffer = new byte[128 * 1024];
      for (int n; (n = in.read(buffer)) > 0; ) digest.update(buffer, 0, n);
    }
    return digest.digest();
  }

  /** The digest of the fs-verity descriptor: a Merkle tree of SHA-256 over pages of 4 KB, without a salt. */
  private static byte[] verity(Path apk) throws IOException {
    long size = Files.size(apk);
    byte[] level;
    try (InputStream in = new BufferedInputStream(Files.newInputStream(apk), 128 * 1024)) {
      level = pages(in, size);
    }
    while (level.length > PAGE) level = pages(new java.io.ByteArrayInputStream(level), level.length);
    byte[] root = digest("SHA-256").digest(level);
    ByteBuffer descriptor = ByteBuffer.allocate(256).order(ByteOrder.LITTLE_ENDIAN);
    descriptor.put((byte) 1).put((byte) 1).put((byte) 12).put((byte) 0).putInt(0).putLong(size).put(root); // version, SHA-256, 2^12
    return digest("SHA-256").digest(descriptor.array());
  }

  /** The digest of each page, in pages filled up with zeros, as the pages they are of. */
  private static byte[] pages(InputStream in, long size) throws IOException {
    ByteArrayOutputStream out = new ByteArrayOutputStream();
    MessageDigest digest = digest("SHA-256");
    for (long at = 0; at < size; at += PAGE) out.writeBytes(digest.digest(Arrays.copyOf(in.readNBytes(PAGE), PAGE)));
    return Arrays.copyOf(out.toByteArray(), (out.size() + PAGE - 1) / PAGE * PAGE);
  }

  /** An APK signing block with a v2 or v3 signature, and where the parts of the file around it are. */
  private record Block(Map<Integer, ByteBuffer> schemes, long start, long directory, long end) {
    static Block of(RandomAccessFile file) throws IOException {
      long size = file.length();
      ByteBuffer tail = read(file, size - Math.min(size, 65557), (int) Math.min(size, 65557));
      int at = tail.capacity() - 22;
      while (at >= 0 && (tail.getInt(at) != 0x06054b50 || tail.getShort(at + 20) != (short) (tail.capacity() - at - 22))) at--;
      if (at < 0) return null;
      long directory = Integer.toUnsignedLong(tail.getInt(at + 16));
      if (directory < 32 || directory > size) return null;
      ByteBuffer foot = read(file, directory - 24, 24);
      long length = foot.getLong(0);
      if (foot.getLong(8) != 0x20676953204b5041L || foot.getLong(16) != 0x3234206b636f6c42L // "APK Sig Block 42"
          || length < 24 || length > directory - 8 || length > Integer.MAX_VALUE) return null;
      Map<Integer, ByteBuffer> schemes = new TreeMap<>();
      ByteBuffer pairs = read(file, directory - length, (int) length - 24);
      while (pairs.remaining() >= 12) {
        ByteBuffer pair = cut(pairs, Math.toIntExact(pairs.getLong()));
        int id = pair.getInt();
        if (id == V2 || id == V3 || id == V31) schemes.put(id, pair.slice().order(ByteOrder.LITTLE_ENDIAN));
      }
      return schemes.isEmpty() ? null : new Block(schemes, directory - length - 8, directory, size - tail.capacity() + at);
    }

    /** The digest each signer's best algorithm has. The signature was checked when the app was installed. */
    void stated(Map<Integer, byte[]> into, int sdk) {
      for (int scheme : new int[] {V31, V3, V2}) {
        if (!schemes.containsKey(scheme)) continue;
        ByteBuffer all = schemes.get(scheme).duplicate().order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer signers = part(all);
        boolean any = false;
        while (signers.hasRemaining()) {
          ByteBuffer signer = part(signers);
          ByteBuffer data = part(signer);
          if (scheme != V2 && (sdk < signer.getInt() || sdk > signer.getInt())) continue;
          any = true;
          ByteBuffer digests = part(data);
          int best = 0;
          byte[] value = null;
          while (digests.hasRemaining()) {
            ByteBuffer digest = part(digests);
            int kind = switch (digest.getInt()) {
              case 0x0101, 0x0103, 0x0201, 0x0301 -> 1;
              case 0x0421, 0x0423, 0x0425 -> 2; // verity's: not a type of Checksum
              case 0x0102, 0x0104, 0x0202 -> 3;
              default -> 0;
            };
            if (kind <= best) continue;
            best = kind;
            ByteBuffer bytes = part(digest);
            bytes.get(value = new byte[bytes.remaining()]);
          }
          if (best == 1) into.put(CHUNKS_SHA256, value);
          if (best == 3) into.put(CHUNKS_SHA512, value);
        }
        if (any) return;
      }
    }

    /** The digest a v2 or v3 signature has, of the file without the signing block, by chunks of 1 MB. */
    byte[] chunks(RandomAccessFile file, String algorithm) throws IOException {
      ByteBuffer end = read(file, this.end, (int) (file.length() - this.end));
      end.putInt(16, (int) start); // where the directory would be without the block
      MessageDigest digest = digest(algorithm);
      ByteArrayOutputStream all = new ByteArrayOutputStream();
      for (long[] part : new long[][] {{0, start}, {directory, this.end}}) {
        for (long at = part[0]; at < part[1]; at += CHUNK) all.writeBytes(chunk(digest, read(file, at, (int) Math.min(CHUNK, part[1] - at)).array()));
      }
      all.writeBytes(chunk(digest, end.array()));
      digest.update((byte) 0x5a);
      digest.update(little(all.size() / digest.getDigestLength()));
      return digest.digest(all.toByteArray());
    }

    private static byte[] chunk(MessageDigest digest, byte[] bytes) {
      digest.update((byte) 0xa5);
      digest.update(little(bytes.length));
      return digest.digest(bytes);
    }

    private static byte[] little(int value) {
      return ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(value).array();
    }

    private static ByteBuffer read(RandomAccessFile file, long at, int size) throws IOException {
      byte[] bytes = new byte[size];
      file.seek(at);
      file.readFully(bytes);
      return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
    }

    private static ByteBuffer part(ByteBuffer from) { return cut(from, from.getInt()); }

    private static ByteBuffer cut(ByteBuffer from, int size) {
      ByteBuffer part = from.slice(from.position(), size).order(ByteOrder.LITTLE_ENDIAN);
      from.position(from.position() + size);
      return part;
    }
  }
}
