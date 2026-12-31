package dev.apksim.art;

import java.io.EOFException;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.GeneralSecurityException;
import java.security.PublicKey;
import java.security.SignatureException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * RecoverySystem.verifyPackage: the whole-file signature of an update package, in the archive's comment. The steps, their
 * order and their messages are the framework's. {@link RecoveryBlock} reads and checks the signature. Nothing here
 * installs an update or restarts a device, so the class's other methods stay unsupported.
 */
final class Recovery {
  static final String TYPE = "Landroid/os/RecoverySystem;";
  private static final String VERIFY = "verifyPackage(Ljava/io/File;Landroid/os/RecoverySystem$ProgressListener;Ljava/io/File;)V";
  private static final String DEVICE_CERTIFICATES = "/system/etc/security/otacerts.zip";
  private static final long PUBLISH_INTERVAL_MS = 500;
  /** The end of central directory record without its comment, and the footer that ends the comment. */
  private static final int RECORD = 22, FOOTER = 6;

  private Recovery() {}

  static Object call(Vm vm, String method, Object[] a) {
    if (!method.equals(VERIFY)) return Platform.MISSING;
    try {
      verify(vm, vm.storage.pathOf(a[0]), a[1], a[2] == null ? DEVICE_CERTIFICATES : vm.storage.pathOf(a[2]));
      return null;
    } catch (IOException | GeneralSecurityException e) { throw new Vm.Thrown(e); }
  }

  private static void progress(Vm vm, Object listener, int percent) {
    if (listener != null) vm.call(listener, "onProgress", "(I)V", percent);
  }

  private static void verify(Vm vm, String path, Object listener, String trusted) throws IOException, GeneralSecurityException {
    try (GuestFiles.Cursor file = vm.storage.cursor(path, false, false, false)) {
      long length = file.size(), start = vm.currentTimeMillis();
      progress(vm, listener, 0);

      byte[] footer = tail(file, length, FOOTER);
      if (footer[2] != -1 || footer[3] != -1) throw new SignatureException("no signature in file (no footer)");
      int comment = footer[4] & 255 | (footer[5] & 255) << 8, signature = footer[0] & 255 | (footer[1] & 255) << 8;
      byte[] end = tail(file, length, comment + RECORD);
      if (!record(end, 0)) throw new SignatureException("no signature in file (bad footer)");
      for (int i = 4; i < end.length - 3; i++)
        if (record(end, i)) throw new SignatureException("EOCD marker found after start of EOCD");

      RecoveryBlock block = new RecoveryBlock(end, end.length - signature);
      X509Certificate certificate = block.certificate();
      if (certificate == null) throw new SignatureException("signature contains no certificates");
      if (!block.signed()) throw new SignatureException("signature contains no signedData");
      Set<PublicKey> keys = keys(vm, trusted);
      // Check the actual signer's key as well as the first certificate in the block.
      X509Certificate signer = block.signer();
      if (!keys.contains(certificate.getPublicKey()) || signer != null && !keys.contains(signer.getPublicKey()))
        throw new SignatureException("signature doesn't match any trusted key");

      boolean verified = block.verify(new Content(vm, file, length - comment - 2, listener, start));
      boolean interrupted = Thread.interrupted();
      progress(vm, listener, 100);
      if (interrupted) throw new SignatureException("verification was interrupted");
      if (!verified) throw new SignatureException("signature digest verification failed");
    }
  }

  private static boolean record(byte[] b, int at) { return b[at] == 'P' && b[at + 1] == 'K' && b[at + 2] == 5 && b[at + 3] == 6; }

  /** The file's last bytes. */
  private static byte[] tail(GuestFiles.Cursor file, long length, int count) throws IOException {
    if (length < count) throw new IOException("offset < 0: " + (length - count));
    byte[] bytes = new byte[count];
    for (int done = 0, n; done < count; done += n) {
      n = file.read((int) (length - count) + done, bytes, done, count - done);
      if (n <= 0) throw new EOFException();
    }
    return bytes;
  }

  /** The keys of the certificates in an archive, each an entry of its own. */
  private static Set<PublicKey> keys(Vm vm, String path) throws IOException, GeneralSecurityException {
    Path copy = vm.storage.archive(path);
    if (copy == null) throw new FileNotFoundException("File doesn't exist: " + path);
    Set<PublicKey> keys = new HashSet<>();
    try (ZipFile zip = new ZipFile(copy.toFile())) {
      CertificateFactory factory = CertificateFactory.getInstance("X.509");
      for (ZipEntry entry : Collections.list(zip.entries()))
        try (InputStream in = zip.getInputStream(entry)) {
          keys.add(((X509Certificate) factory.generateCertificate(in)).getPublicKey());
        }
    } finally { Files.deleteIfExists(copy); }
    return keys;
  }

  /** What the signature covers: all of the package but the archive's comment and its length. Tells the listener as it is read. */
  private static final class Content extends InputStream {
    private final Vm vm;
    private final GuestFiles.Cursor file;
    private final long size;
    private final Object listener;
    private long done, published;
    private int percent;

    Content(Vm vm, GuestFiles.Cursor file, long size, Object listener, long start) {
      this.vm = vm;
      this.file = file;
      this.size = size;
      this.listener = listener;
      published = start;
    }

    @Override public int read() { throw new UnsupportedOperationException(); }

    @Override public int read(byte[] b, int off, int len) throws IOException {
      // An interrupted caller ends it early, and hears so once the flag has been cleared.
      if (done >= size || Thread.currentThread().isInterrupted()) return -1;
      int n = file.read((int) done, b, off, (int) Math.min(len, size - done));
      if (n < 0) return -1;
      done += n;
      long now = vm.currentTimeMillis();
      int p = (int) (done * 100 / size);
      if (listener != null && p > percent && now - published > PUBLISH_INTERVAL_MS) {
        percent = p;
        published = now;
        progress(vm, listener, p);
      }
      return n;
    }
  }
}
