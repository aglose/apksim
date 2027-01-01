package androidx.window.extensions.core.util.function;

/** Same interface as androidx.window.extensions.core so WindowLayoutComponent can name it in any APK. */
@FunctionalInterface
public interface Consumer<T> {
  void accept(T t);
}
