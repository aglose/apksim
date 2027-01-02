package dev.apksim.plugin;

interface Named {
  default String name() {
    return "named";
  }
}
