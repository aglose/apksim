package dev.apksim.platformfixture;

import static dev.apksim.platformfixture.Facts.fact;

import android.os.Environment;
import java.lang.reflect.AccessibleObject;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

/** Reflection as JSON and plugin libraries use it. */
final class Members {
  private Members() {}

  static final class Kept {
    private final String word;
    private int count = 3;
    private Kept(String word) { this.word = word; }
    private String twice() { return word + word; }
  }

  static void look() {
    fact("members.together", () -> {
      Constructor<Kept> make = Kept.class.getDeclaredConstructor(String.class);
      Method twice = Kept.class.getDeclaredMethod("twice");
      Field count = Kept.class.getDeclaredField("count");
      AccessibleObject.setAccessible(new AccessibleObject[]{make, twice, count}, true);
      Kept kept = make.newInstance("ab");
      count.setInt(kept, count.getInt(kept) + 1);
      return make.isAccessible() + " " + twice.invoke(kept) + " " + count.get(kept);
    });
    fact("members.memory", () -> {
      Class<?> memory = Class.forName("libcore.io.Memory");
      StringBuilder found = new StringBuilder();
      for (Class<?> word : new Class<?>[]{long.class, int.class}) {
        String name = word == long.class ? "Long" : "Int";
        found.append(memory.getMethod("peek" + name, long.class, boolean.class).getReturnType()).append(' ');
        found.append(memory.getMethod("poke" + name, long.class, word, boolean.class).getReturnType()).append(' ');
      }
      memory.getMethod("pokeByteArray", long.class, byte[].class, int.class, int.class);
      return found.append(memory.getMethod("peekByte", long.class).getReturnType());
    });
    fact("folders", () -> {
      StringBuilder names = new StringBuilder();
      for (Field field : Environment.class.getFields())
        if (field.getName().startsWith("DIRECTORY_") && !field.getName().endsWith("_ANDROID")) // hidden
          names.append(field.get(null)).append(' ');
      String[] all = names.toString().split(" ");
      java.util.Arrays.sort(all);
      return String.join(" ", all) + " " + Environment.DIRECTORY_RINGTONES + Environment.DIRECTORY_PODCASTS;
    });
    fact("members.nothing", () -> {
      Field[] none = {};
      AccessibleObject.setAccessible(none, true);
      return none.length;
    });
  }
}
