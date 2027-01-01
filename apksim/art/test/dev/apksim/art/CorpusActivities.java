package dev.apksim.art;

import java.nio.file.Path;

/** Enumerate enabled components from the APK being tested, even when it predates the source tree. */
public final class CorpusActivities {
  public static void main(String[] args) throws Exception {
    Apk.read(Path.of(args[0])).manifest().activities().forEach(System.out::println);
  }
}
