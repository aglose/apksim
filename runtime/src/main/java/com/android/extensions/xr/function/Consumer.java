package com.android.extensions.xr.function;

/** The library's callback type. */
@FunctionalInterface
public interface Consumer<T> {
  void accept(T value);
}
