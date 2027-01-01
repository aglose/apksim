package dev.apksim.composeapp;

import java.lang.reflect.Method;

/** Calls that Kotlin cannot write: it gives a method without arguments an empty array, never null. */
final class ReflectiveCalls {
  private ReflectiveCalls() {}

  static Object withNullArguments(Method m, Object receiver) throws ReflectiveOperationException {
    return m.invoke(receiver, (Object[]) null);
  }
}
