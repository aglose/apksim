package dev.apksim;

import java.io.File;
import java.nio.file.Path;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Function;

/** What was read of an APK, kept until its file has another time or size. Both engines have the signers of other apps in one. */
public final class PerApk<T> {
  private record Kept<T>(long time, long size, T value) {}
  private final Map<Path, Kept<T>> all = new ConcurrentHashMap<>();
  private final Function<Path, T> read;

  public PerApk(Function<Path, T> read) { this.read = read; }

  public T of(Path apk) {
    File file = apk.toFile();
    long time = file.lastModified(), size = file.length();
    Kept<T> kept = all.get(apk);
    if (kept == null || kept.time != time || kept.size != size) all.put(apk, kept = new Kept<>(time, size, read.apply(apk)));
    return kept.value;
  }
}
