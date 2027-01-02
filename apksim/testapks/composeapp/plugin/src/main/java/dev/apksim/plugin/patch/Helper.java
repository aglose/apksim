package dev.apksim.plugin.patch;

import java.util.function.Supplier;

/** Package-private: the app's loader must define it beside {@link Added}. */
class Helper {
  String join(Supplier<String> s) {
    return s.get() + "+helper";
  }
}
