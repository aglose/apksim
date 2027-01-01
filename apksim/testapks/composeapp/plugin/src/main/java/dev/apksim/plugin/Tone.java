package dev.apksim.plugin;

import java.util.Locale;

enum Tone {
  WARM,
  COLD;

  String label() {
    return name().toLowerCase(Locale.ROOT);
  }
}
