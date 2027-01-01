package dev.apksim.art;

import java.util.*;

/**
 * A UI engine that brings its own renderer treats a missing GPU as fatal, and has a documented switch for a device without
 * one. Flutter's is `flutter run --enable-software-rendering`, which its tool passes on for the engine's initialization.
 * The engine then draws with Skia into the window's buffers. With {@code --renderer metal} and ANGLE it draws with
 * OpenGL ES instead.
 */
final class SoftwareEngines {
  private static final String FLUTTER = "Lio/flutter/embedding/engine/FlutterJNI;";

  /** The words of a native call, with the switches for this device when it initializes such an engine. */
  static Object[] words(String owner, String key, Object[] words, Vm vm) {
    if (!owner.equals(FLUTTER) || !key.startsWith("nativeInit(Landroid/content/Context;[Ljava/lang/String;")) return words;
    if (!(words[1] instanceof Object[] given)) return words;
    boolean gpu = vm.framework.graphics.gles && Gpu.chosen() == Gpu.Renderer.METAL && Gles.get() != null;
    List<Object> all = new ArrayList<>();
    for (Object o : given) if (!String.valueOf(o).startsWith("--enable-impeller") && !String.valueOf(o).startsWith("--impeller-backend")) all.add(o);
    // Impeller, the other renderer, has no software backend, and on OpenGL ES it smooths edges only with
    // EXT_multisampled_render_to_texture, which ANGLE's Metal backend here lacks.
    all.add("--enable-impeller=false");
    if (!gpu && !all.contains("--enable-software-rendering")) all.add("--enable-software-rendering");
    Object[] copy = words.clone();
    copy[1] = all.toArray(new String[0]);
    return copy;
  }
}
