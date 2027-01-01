package dev.apksim.art;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.file.Path;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.zip.ZipFile;

/**
 * The certificates an APK names as its signers: the v3 or v2 signing block, else the v1 signature file. They are
 * read, not verified. The app sees the same bytes as after an install, which already checked them on a phone.
 * {@link VerifiedApk} is the one that checks a file.
 */
final class Signing {
  private static final int V2 = 0x7109871a, V3 = 0xf05368c0, V31 = 0x1b93ad61;

  private Signing() {}

  /** What a SigningInfo tells. {@code past} has every certificate of a rotated key, oldest first, and is null for another. */
  record Details(int scheme, List<byte[]> signers, List<byte[]> past) {
    /** The same signers, in any order. */
    boolean matches(Details other) { return signers.size() == other.signers.size() && set(signers).equals(set(other.signers)); }
    private static Set<ByteBuffer> set(List<byte[]> all) {
      Set<ByteBuffer> set = new HashSet<>();
      for (byte[] each : all) set.add(ByteBuffer.wrap(each));
      return set;
    }
  }

  static final dev.apksim.PerApk<Details> PEERS = new dev.apksim.PerApk<>(apk -> new Details(scheme(apk), certificates(apk), null));

  static List<byte[]> certificates(Path apk) {
    try {
      List<byte[]> found = block(apk);
      return found.isEmpty() ? jar(apk) : found;
    } catch (IOException | CertificateException | RuntimeException e) {
      return List.of(); // a damaged signature reads as an unsigned APK
    }
  }

  private static List<byte[]> block(Path apk) throws IOException {
    try (RandomAccessFile file = new RandomAccessFile(apk.toFile(), "r")) {
      int tail = (int) Math.min(file.length(), 65557);
      ByteBuffer end = read(file, file.length() - tail, tail);
      int at = tail - 22;
      while (at >= 0 && end.getInt(at) != 0x06054b50) at--;
      if (at < 0) return List.of();
      long directory = Integer.toUnsignedLong(end.getInt(at + 16));
      if (directory < 32) return List.of();
      ByteBuffer foot = read(file, directory - 24, 24);
      if (foot.getLong(8) != 0x20676953204b5041L || foot.getLong(16) != 0x3234206b636f6c42L) return List.of(); // APK Sig Block 42
      long size = foot.getLong(0);
      if (size < 24 || size > directory - 8 || size > 32 << 20) return List.of();
      ByteBuffer pairs = read(file, directory - size, (int) size - 24);
      ByteBuffer v2 = null, v3 = null;
      while (pairs.remaining() >= 12) {
        int length = Math.toIntExact(pairs.getLong());
        ByteBuffer pair = cut(pairs, length);
        int id = pair.getInt();
        if (id == V2) v2 = pair;
        else if (id == V3 || id == V31 && v3 == null) v3 = pair;
      }
      ByteBuffer scheme = v3 != null ? v3 : v2;
      if (scheme == null) return List.of();
      SCHEME.set(v3 != null ? 3 : 2);
      List<byte[]> result = new ArrayList<>();
      ByteBuffer signers = cut(scheme, scheme.getInt());
      while (signers.hasRemaining()) {
        ByteBuffer signer = cut(signers, signers.getInt());
        ByteBuffer data = cut(signer, signer.getInt());
        cut(data, data.getInt()); // digests
        ByteBuffer list = cut(data, data.getInt());
        if (!list.hasRemaining()) continue;
        byte[] certificate = new byte[list.getInt()];
        list.get(certificate);
        result.add(certificate);
      }
      return result;
    }
  }

  private static ByteBuffer read(RandomAccessFile file, long at, int size) throws IOException {
    byte[] bytes = new byte[size];
    file.seek(at);
    file.readFully(bytes);
    return ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
  }

  private static ByteBuffer cut(ByteBuffer from, int size) {
    ByteBuffer part = from.slice(from.position(), size).order(ByteOrder.LITTLE_ENDIAN);
    from.position(from.position() + size);
    return part;
  }

  private static List<byte[]> jar(Path apk) throws IOException, CertificateException {
    try (ZipFile zip = new ZipFile(apk.toFile())) {
      var entry = zip.stream().filter(e -> e.getName().matches("META-INF/[^/]+\\.(RSA|DSA|EC)")).findFirst();
      if (entry.isEmpty()) return List.of();
      byte[] bytes;
      try (var in = zip.getInputStream(entry.get())) { bytes = in.readAllBytes(); }
      var chain = CertificateFactory.getInstance("X.509").generateCertificates(new ByteArrayInputStream(bytes));
      return chain.isEmpty() ? List.of() : List.of(chain.iterator().next().getEncoded());
    }
  }

  /** The version of the scheme the certificates come from, or 0 without a signature. */
  static int scheme(Path apk) {
    try {
      SCHEME.remove();
      if (!block(apk).isEmpty()) return SCHEME.get();
      return jar(apk).isEmpty() ? 0 : 1;
    } catch (IOException | CertificateException | RuntimeException e) { return 0; }
  }
  private static final ThreadLocal<Integer> SCHEME = new ThreadLocal<>();

  static java.security.PublicKey key(byte[] certificate) {
    try { return CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(certificate)).getPublicKey(); }
    catch (CertificateException e) { throw new IllegalStateException(e); } // it was read as one before
  }
}
