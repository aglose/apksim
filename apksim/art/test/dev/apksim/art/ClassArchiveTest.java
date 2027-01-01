package dev.apksim.art;

/** The class archive's list and options, and that a launch without one still finds the platform's files. */
public final class ClassArchiveTest {
  private static void same(Object expected, Object actual) { if (!expected.equals(actual)) throw new AssertionError(expected + " but " + actual); }

  public static void main(String[] args) throws Exception {
    same("\"-XX:SharedArchiveFile=C:\\\\a b\\\\art.jsa\"", ClassArchive.argument("-XX:SharedArchiveFile=C:\\a b\\art.jsa"));
    same(true, ClassArchive.listed("java/lang/Object id: 0"));
    same(true, ClassArchive.listed("@lambda-form-invoker [LF_RESOLVE] java.lang.invoke.Invokers$Holder linkToTargetMethod L_V"));
    for (String line : new String[]{"", "# NOTE", "[apksim] first-frame", "a/B id: 7 super: 0 source: file:/a.jar"}) same(false, ClassArchive.listed(line));
    // The build unpacks the platform's files. None may be missing, and none is held.
    int files = 0;
    try (var jar = new java.util.jar.JarFile(new java.io.File(ClassArchive.class.getProtectionDomain().getCodeSource().getLocation().toURI()))) {
      // A -jar parent has no explicit exports to pass on. A classpath launch can already have them all.
      var child = new java.util.ArrayList<String>();
      ArtProcesses.addChildExports(child);
      var exports = jar.getManifest().getMainAttributes().getValue("Add-Exports").split(" +");
      for (String entry : exports) same(true, child.contains("--add-exports=" + entry + "=ALL-UNNAMED"));
      ArtProcesses.addChildExports(child);
      same(exports.length, child.size());
      for (var e : java.util.Collections.list(jar.entries())) if (e.getName().startsWith("dev/apksim/art/framework/res/") && !e.isDirectory()) files++;
      if (jar.getEntry("dev/apksim/art/framework.zip") != null) throw new AssertionError("the packed files are in the jar too");
    }
    if (files < 1000) throw new AssertionError(files + " platform files");
    System.out.println("class archive checks passed");
  }
}
