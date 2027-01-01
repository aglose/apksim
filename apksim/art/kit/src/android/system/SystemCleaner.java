package android.system;

import java.lang.ref.Cleaner;

/** The cleaner shared by the whole app. */
public final class SystemCleaner {
  private static final Cleaner CLEANER = Cleaner.create();
  private SystemCleaner() {}
  public static Cleaner cleaner() { return CLEANER; }
}
