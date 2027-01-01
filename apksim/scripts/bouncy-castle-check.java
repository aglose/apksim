import dev.apksim.dex.ClassHash;
import dev.apksim.dex.DexFile;
import java.nio.ByteBuffer;
import java.security.*;
import java.util.*;
import java.util.zip.ZipFile;

/**
 * What an app's own Bouncy Castle asks of the runtime, checked without a launch by library-fixture-check.sh:
 *
 * - The runtime's relocated copy (scripts/relocate-libs.java) still finds everything it registers by name. Its providers
 *   name ~2,500 services' classes in strings, whole or put together from prefixes; a name left unmapped fails only when
 *   an app asks for that algorithm, and one in a SupportedKeyClasses attribute not even then (the JCA skips it). Every
 *   service's class must be a relocated one that loads and can be made, and every key class must load.
 * - A provider an app puts first in the list is never asked to hash the classes apksim loads ({@link ClassHash}): a real
 *   Bouncy Castle there would need a class of its own for it, hashed in turn, until the stack overflows.
 *
 * java -cp work/apksim.jar:BCPROV_JAR scripts/bouncy-castle-check.java testapks/library-fixture/library-fixture.apk
 */
public class BouncyCastleCheck {
  static final String PKG = "apksim.relocated.org.bouncycastle.";

  public static void main(String[] a) throws Exception {
    List<String> bad = new ArrayList<>();
    int services = 0, keyClasses = 0;
    for (String name : new String[] {"jce.provider.BouncyCastleProvider", "pqc.jcajce.provider.BouncyCastlePQCProvider"}) {
      Provider p = (Provider) Class.forName(PKG + name).getDeclaredConstructor().newInstance();
      Security.addProvider(p);
      int before = services;
      for (Provider.Service s : p.getServices()) {
        services++;
        String what = p.getName() + " " + s.getType() + "." + s.getAlgorithm();
        if (!s.getClassName().startsWith(PKG)) bad.add(what + " is " + s.getClassName());
        try {
          Class.forName(s.getClassName());
          // These take a parameter: their classes have loaded, which is all a name decides.
          if (s.getType().equals("CertStore") || s.getType().equals("KDF")) continue;
          s.newInstance(null);
        } catch (Throwable e) {
          bad.add(what + " (" + s.getClassName() + "): " + e);
        }
        String keys = s.getAttribute("SupportedKeyClasses");
        if (keys == null) continue;
        for (String k : keys.split("\\|")) {
          keyClasses++;
          try {
            Class.forName(k);
          } catch (Throwable e) {
            bad.add(what + " SupportedKeyClasses: " + e);
          }
        }
      }
      if (services - before < 100) bad.add(p.getName() + " registers only " + (services - before) + " services");
      Security.removeProvider(p.getName());
    }
    for (String b : bad.subList(0, Math.min(10, bad.size()))) System.out.println("FAIL " + b);
    if (!bad.isEmpty()) {
      System.out.println("FAIL " + bad.size() + " of the relocated Bouncy Castle's names do not resolve");
      System.exit(1);
    }
    System.out.println("ok   the relocated Bouncy Castle's " + services + " services and " + keyClasses + " key classes load by name");

    DexFile dex;
    try (ZipFile z = new ZipFile(a[0])) {
      dex = new DexFile(ByteBuffer.wrap(z.getInputStream(z.getEntry("classes.dex")).readAllBytes()));
    }
    byte[] want = ClassHash.of(dex, 0);
    Security.insertProviderAt(new AppProvider(), 1);
    if (MessageDigest.getInstance("SHA-256").getProvider() instanceof AppProvider == false) throw new AssertionError("not first");
    asked = 0;
    byte[] got = ClassHash.of(dex, 0);
    if (want == null || asked != 0 || !Arrays.equals(want, got)) {
      System.out.println("FAIL a class's hash came from the app's security provider");
      System.exit(1);
    }
    System.out.println("ok   classes are hashed without the app's security providers");
  }

  static int asked;

  /** An app's provider, first in the list, with a SHA-256 of its own. */
  static final class AppProvider extends Provider {
    AppProvider() {
      super("App", "1", "");
      put("MessageDigest.SHA-256", "unused");
    }

    @Override public Service getService(String type, String algorithm) {
      if (!type.equals("MessageDigest") || !algorithm.equals("SHA-256")) return null;
      asked++;
      return new Service(this, type, algorithm, "unused", null, null) {
        @Override public Object newInstance(Object parameter) {
          return new MessageDigest("SHA-256") {
            @Override protected void engineUpdate(byte b) {}
            @Override protected void engineUpdate(byte[] b, int off, int len) {}
            @Override protected void engineReset() {}
            @Override protected byte[] engineDigest() { return new byte[32]; }
          };
        }
      };
    }
  }
}
