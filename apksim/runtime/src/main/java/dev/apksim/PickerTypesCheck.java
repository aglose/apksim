package dev.apksim;

/**
 * Checks {@link ActivityResults#offered} on a plain JVM (scripts/check-picker-types.sh): the types a picker offers are
 * the EXTRA_MIME_TYPES an app gives, without the intent's own "any type" in front of them, which would offer every file
 * (the Mac panel and the on-screen picker both take it from here).
 */
public final class PickerTypesCheck {
  private PickerTypesCheck() {}

  public static void main(String[] args) {
    int failed = 0;
    failed += expect("*/* with EXTRA_MIME_TYPES", ActivityResults.offered("*/*",
        new String[] {"image/heic", "video/x-matroska"}), "image/heic,video/x-matroska");
    failed += expect("*/* with one extra", ActivityResults.offered("*/*", new String[] {"text/plain"}), "text/plain");
    failed += expect("*/* without extras", ActivityResults.offered("*/*", null), "*/*");
    failed += expect("*/* with no extras given", ActivityResults.offered("*/*", new String[0]), "*/*");
    failed += expect("image/* without extras", ActivityResults.offered("image/*", null), "image/*");
    if (failed > 0) {
      System.err.println("picker types: " + failed + " check(s) failed");
      System.exit(1);
    }
    System.out.println("picker types: passed");
  }

  private static int expect(String name, String got, String want) {
    if (want.equals(got)) return 0;
    System.err.println("FAIL " + name + ": want \"" + want + "\", got \"" + got + "\"");
    return 1;
  }
}
