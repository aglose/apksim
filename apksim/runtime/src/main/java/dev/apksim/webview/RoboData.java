package dev.apksim.webview;

import java.lang.reflect.Field;

/**
 * For {@code $$robo$getData()} in a subclass of an abstract framework class (WebSettings, CookieManager...):
 * Robolectric's instrumented classes have the method, which javac does not see (it is synthetic), so each subclass
 * here says it again and reads the field the framework class holds.
 */
final class RoboData {
  private RoboData() {}

  private static final ClassValue<Field> FIELD = new ClassValue<>() {
    @Override
    protected Field computeValue(Class<?> type) {
      try {
        return type.getField("__robo_data__");
      } catch (NoSuchFieldException e) {
        throw new IllegalStateException(e);
      }
    }
  };

  static Object of(Object o) {
    try {
      return FIELD.get(o.getClass()).get(o);
    } catch (IllegalAccessException e) {
      throw new IllegalStateException(e);
    }
  }
}
