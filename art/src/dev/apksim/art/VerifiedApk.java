package dev.apksim.art;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.lang.reflect.InvocationTargetException;
import java.nio.file.Path;
import java.security.GeneralSecurityException;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.jar.JarInputStream;

/**
 * Who signed an APK file, once its signature is checked over the whole file: PackageManager.getVerifiedSigningInfo.
 * Google's own apksig does all the checking, as in apksigner. What is here chooses the scheme as Android does and words a
 * refusal as android.util.apk and android.util.jar do. {@link Signing} separately reads installed package metadata.
 */
final class VerifiedApk {
  /** PackageManager.INSTALL_PARSE_FAILED_... */
  static final int UNEXPECTED_EXCEPTION = -102, NO_CERTIFICATES = -103, INCONSISTENT_CERTIFICATES = -104;
  private static final int JAR = 1, V2 = 2, V3 = 3, V4 = 4;
  /** Only an install asks for this. The call takes a file with any target SDK, from the scheme its caller names. */
  private static final String TARGET_SDK = "MIN_SIG_SCHEME_FOR_TARGET_SDK_NOT_MET";

  private VerifiedApk() {}

  /** What SigningInfoException tells. The cause is a JDK exception or null: an app cannot see apksig's own. */
  static final class Refused extends Exception {
    final int code;
    Refused(int code, String message, Throwable cause) {
      super(message, cause);
      this.code = code;
    }
  }

  /** apksig, from the jar beside this class. Its classes stay out of the engine's class path, which an app's code can ask. */
  private static final class Library extends ClassLoader {
    private final Map<String, byte[]> classes = new HashMap<>();

    Library(InputStream jar) throws IOException {
      super(ClassLoader.getPlatformClassLoader());
      try (JarInputStream in = new JarInputStream(jar)) {
        for (var entry = in.getNextJarEntry(); entry != null; entry = in.getNextJarEntry())
          if (entry.getName().endsWith(".class")) classes.put(entry.getName(), in.readAllBytes());
      }
    }

    @Override protected Class<?> findClass(String name) throws ClassNotFoundException {
      byte[] bytes = classes.get(name.replace('.', '/') + ".class");
      if (bytes == null) throw new ClassNotFoundException(name);
      return defineClass(name, bytes, 0, bytes.length);
    }

    /** ApkVerifier.Builder, or null in a build without the jar. */
    static final Class<?> BUILDER = load();
    private static Class<?> load() {
      try (InputStream jar = VerifiedApk.class.getResourceAsStream("apksig.jar")) {
        return jar == null ? null : new Library(jar).loadClass("com.android.apksig.ApkVerifier$Builder");
      } catch (IOException e) {
        throw new UncheckedIOException(e);
      } catch (ClassNotFoundException e) {
        throw new IllegalStateException(e);
      }
    }
  }

  /** Whether this build has the verifier. Without it the call is an unsupported one, never an unchecked answer. */
  static boolean available() { return Library.BUILDER != null; }

  /** The signers of a file the guest knows as {@code name}, signed with scheme {@code atLeast} or newer. */
  static Signing.Details verify(Path file, String name, int atLeast, int sdk) throws Refused {
    // Scheme v4 has its signature in the file system (incfs), so no file here has one.
    if (atLeast >= V4) throw missing(name, atLeast);
    Object result;
    List<?> errors;
    try {
      Object builder = Library.BUILDER.getConstructor(File.class).newInstance(file.toFile());
      call(builder, "setMinCheckedPlatformVersion", sdk);
      call(builder, "setMaxCheckedPlatformVersion", sdk);
      result = call(call(builder, "build"), "verify");
      errors = (List<?>) call(result, "getAllErrors");
      boolean verified = is(result, "isVerified"), v1 = is(result, "isVerifiedUsingV1Scheme");
      if (!verified && v1 && !errors.isEmpty()) {
        verified = true;
        for (Object error : errors) verified &= issue(error).equals(TARGET_SDK);
      }
      int scheme = verified ? is(result, "isVerifiedUsingV3Scheme") || is(result, "isVerifiedUsingV31Scheme") ? V3
          : is(result, "isVerifiedUsingV2Scheme") ? V2 : v1 ? JAR : 0 : claimed(errors);
      if (scheme < atLeast) throw missing(name, atLeast);
      if (!verified) throw refusal(name, scheme, errors);
      if (scheme == 0) throw new IllegalStateException("verified by no scheme");
      if (scheme == JAR) checkStart(file, name);
      return details(result, scheme);
    } catch (InvocationTargetException e) {
      if (e.getCause() instanceof Error failure) throw failure; // not the file's
      throw broken(name, e.getCause());
    } catch (IOException | GeneralSecurityException e) {
      throw broken(name, e);
    } catch (ReflectiveOperationException e) {
      throw new IllegalStateException(e); // not the apksig this was written for
    }
  }

  private static Signing.Details details(Object result, int scheme) throws ReflectiveOperationException, GeneralSecurityException {
    List<byte[]> signers = new ArrayList<>();
    if (scheme == JAR) for (Object signer : (List<?>) call(result, "getV1SchemeSigners")) signers.add(encoded(call(signer, "getCertificate")));
    else for (Object signer : (List<?>) call(result, "getSignerCertificates")) signers.add(encoded(signer));
    if (signers.isEmpty()) throw new GeneralSecurityException("no signers");
    List<byte[]> past = null;
    Object lineage = scheme == V3 ? call(result, "getSigningCertificateLineage") : null;
    if (lineage != null) {
      past = new ArrayList<>();
      for (Object each : (List<?>) call(lineage, "getCertificatesInLineage")) past.add(encoded(each));
    }
    return new Signing.Details(scheme, signers, past);
  }

  private static byte[] encoded(Object certificate) throws GeneralSecurityException { return ((X509Certificate) certificate).getEncoded(); }

  /** Scheme v1 signs the entries and not the file, so Android's reader takes no archive with something before the first one. */
  private static void checkStart(Path file, String name) throws IOException, Refused {
    try (InputStream in = new FileInputStream(file.toFile())) {
      if (!Arrays.equals(in.readNBytes(4), new byte[]{'P', 'K', 3, 4})) throw broken(name, new IOException("Invalid file"));
    }
  }

  /** The newest scheme a file that did not verify has a signature of. JAR for one without any: Android tries that one last. */
  private static int claimed(List<?> errors) throws ReflectiveOperationException {
    int scheme = JAR;
    for (Object error : errors) scheme = Math.max(scheme, issue(error).startsWith("V3") ? V3 : issue(error).startsWith("V2") ? V2 : JAR);
    return scheme;
  }

  // Android's words for a refusal

  private static Refused missing(String name, int atLeast) {
    return new Refused(NO_CERTIFICATES, atLeast > V4 ? "No signature found in package of version " + atLeast + " or newer for package " + name
        : "No APK Signature Scheme v" + atLeast + " signature in package " + name, null);
  }

  private static Refused uncertified(String name, String entry) {
    return new Refused(NO_CERTIFICATES, "Package " + name + " has no certificates at entry " + entry, null);
  }

  private static Refused broken(String name, Throwable cause) {
    String text = String.valueOf(cause.getMessage()), entry = "Malformed ZIP entry: ";
    Throwable shown = cause instanceof GeneralSecurityException || cause.getClass().getClassLoader() == null ? cause
        // Android's reader has no entry whose local header says something else than the central directory.
        : text.startsWith(entry) ? new SecurityException("File " + text.substring(entry.length()) + " in manifest does not exist")
        : new IOException("Invalid file: " + text);
    return new Refused(NO_CERTIFICATES, "Failed to collect certificates from " + name, shown);
  }

  private static Refused refusal(String name, int scheme, List<?> errors) throws ReflectiveOperationException {
    if (errors.isEmpty()) return broken(name, new SecurityException("not verified"));
    Object error = errors.get(0);
    if (scheme != JAR) return new Refused(NO_CERTIFICATES, "Failed to collect certificates from " + name + " using APK Signature Scheme v" + scheme,
        new SecurityException(error.toString()));
    Object[] p = (Object[]) call(error, "getParams");
    return switch (issue(error)) {
      case "JAR_SIG_NO_MANIFEST", "JAR_SIG_NO_SIGNATURES" -> uncertified(name, "AndroidManifest.xml");
      case "JAR_SIG_NO_ZIP_ENTRY_DIGEST_IN_MANIFEST", "JAR_SIG_ZIP_ENTRY_NOT_SIGNED" -> uncertified(name, (String) p[0]);
      case "JAR_SIG_ZIP_ENTRY_SIGNERS_MISMATCH" ->
          new Refused(INCONSISTENT_CERTIFICATES, "Package " + name + " has mismatched certificates at entry " + p[0], null);
      case "JAR_SIG_ZIP_ENTRY_DIGEST_DID_NOT_VERIFY" -> new Refused(UNEXPECTED_EXCEPTION, "Failed reading " + p[0] + " in " + name,
          new SecurityException(p[2] + " has invalid digest for " + p[0] + " in " + name));
      case "JAR_SIG_MANIFEST_SECTION_DIGEST_DID_NOT_VERIFY" ->
          broken(name, new SecurityException(p[2] + " has invalid digest for " + p[0] + " in " + name));
      case "JAR_SIG_DID_NOT_VERIFY" -> broken(name, new SecurityException(name + " failed verification of " + p[1]));
      case "JAR_SIG_MISSING_ZIP_ENTRY_REFERENCED_IN_MANIFEST" -> broken(name, new SecurityException("File " + p[0] + " in manifest does not exist"));
      case "JAR_SIG_DUPLICATE_ZIP_ENTRY" -> broken(name, new IOException("Duplicate entry: " + p[0]));
      default -> broken(name, new SecurityException(error.toString()));
    };
  }

  // Reflection: the engine also builds without the jar, as the class loader above finds its classes

  private static String issue(Object error) throws ReflectiveOperationException { return ((Enum<?>) call(error, "getIssue")).name(); }
  private static boolean is(Object on, String method) throws ReflectiveOperationException { return (boolean) call(on, method); }
  private static Object call(Object on, String method) throws ReflectiveOperationException { return on.getClass().getMethod(method).invoke(on); }
  private static void call(Object on, String method, int value) throws ReflectiveOperationException {
    on.getClass().getMethod(method, int.class).invoke(on, value);
  }
}
