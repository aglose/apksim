package fixture;

import fixture.hidden.Finals;
import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.function.Supplier;

/**
 * Final fields written the way code for Android writes them: FINAL cleared in Field's private {@code accessFlags}
 * (Expo's ReactActivityDelegateWrapper, issue 1048), and static ones, which ART lets an app write once accessible
 * while it targets 36 or lower. TranslatorCheck runs this for both sides of that change.
 */
final class FinalFields {
  private FinalFields() {}

  static void run(StringBuilder out) throws ReflectiveOperationException {
    boolean staticsWritable = Integer.getInteger("fixture.target", 36) <= 36;
    Finals h = new Finals("old");

    // Expo's sequence, call for call.
    Field delegate = Finals.class.getDeclaredField("delegate");
    delegate.setAccessible(true);
    Field modifiers = Field.class.getDeclaredField("accessFlags");
    modifiers.setAccessible(true);
    modifiers.setInt(delegate, delegate.getModifiers() & ~Modifier.FINAL);
    delegate.set(h, "new");
    Checks.expect(out, "a final field written through accessFlags", "new", h.delegate());
    Checks.expect(out, "that Field's modifiers", Modifier.PRIVATE, delegate.getModifiers());
    Checks.expect(out, "another Field for it", Modifier.PRIVATE | Modifier.FINAL,
        Finals.class.getDeclaredField("delegate").getModifiers());
    Checks.expect(out, "accessFlags read back", Modifier.PRIVATE, modifiers.getInt(delegate));
    Checks.expect(out, "accessFlags itself", "private int java.lang.reflect.Field.accessFlags", modifiers.toString());

    Field mine = Finals.class.getDeclaredField("delegate");
    modifiers.setInt(mine, mine.getModifiers() & ~Modifier.FINAL);
    Checks.expect(out, "cleared, not accessible, by the class itself", "own", h.writeOwn(mine, "own"));
    Checks.expect(out, "cleared, not accessible, private to another class", "refused", set(mine, h, "x"));
    Field open = Finals.class.getDeclaredField("open");
    Checks.expect(out, "public final, not accessible", "refused", set(open, h, "x"));
    modifiers.setInt(open, open.getModifiers() & ~Modifier.FINAL);
    Checks.expect(out, "public final, cleared, not accessible", "x", set(open, h, "x"));

    Field flags = Field.class.getDeclaredField("accessFlags");
    try {
      flags.setInt(delegate, 0);
      out.append("accessFlags written without setAccessible\n");
    } catch (IllegalAccessException expected) {
      // private, as on ART
    }
    boolean listed = false;
    for (Field f : Field.class.getDeclaredFields()) listed |= f.equals(flags);
    Checks.expect(out, "accessFlags listed", true, listed);
    try {
      Field.class.getDeclaredField("modifiers");
      out.append("Field.modifiers, the JDK's name, was found\n");
    } catch (NoSuchFieldException expected) {
      // ART has no such field
    }

    String before = "name maker false 1 c 1 1 1 1.0 1.0 shown";
    Checks.expect(out, "a static final field, not accessible", "refused", set(Finals.class.getField("SHOWN"), null, "x"));
    Field shown = Finals.class.getField("SHOWN");
    modifiers.setInt(shown, shown.getModifiers() & ~Modifier.FINAL);
    Checks.expect(out, "a cleared static final field read", "shown", shown.get(null));
    set(shown, null, "SHOWN");
    write("NAME", "NAME");
    Supplier<String> maker = () -> "MAKER";
    write("MAKER", maker);
    if (staticsWritable) {
      field("Z").setBoolean(null, true);
      field("B").setByte(null, (byte) 2);
      field("C").setChar(null, 'C');
      field("S").setShort(null, (short) 2);
      field("I").setInt(null, 2);
      field("J").setInt(null, 2); // widened
      field("F").setFloat(null, 2);
      field("D").set(null, 2.0);
    }
    Checks.expect(out, "static final fields", staticsWritable ? "NAME MAKER true 2 C 2 2 2 2.0 2.0 SHOWN" : before, Finals.statics());
    Field i = field("I");
    i.getInt(null); // read first, as a debugger-like caller does
    modifiers.setInt(i, i.getModifiers() & ~Modifier.FINAL);
    Checks.expect(out, "a cleared, accessible static final int read", staticsWritable ? 2 : 1, i.getInt(null));
    Checks.expect(out, "a cleared, accessible static final int written", staticsWritable ? 3 : "refused", set(i, null, 3));
    try {
      field("NAME").set(null, 5);
      out.append("an Integer written to a String field\n");
    } catch (IllegalArgumentException expected) {
      if (!staticsWritable) out.append("refused for its type, not for being final\n");
    } catch (IllegalAccessException e) {
      if (staticsWritable) out.append("a wrong type: ").append(e).append('\n');
    }
    Field late = Finals.Late.class.getDeclaredField("VALUE");
    late.setAccessible(true);
    set(late, null, "written");
    Checks.expect(out, "a class first used by the write", staticsWritable ? "written" : "init", Finals.Late.value());
  }

  private static Field field(String name) throws NoSuchFieldException {
    Field f = Finals.class.getDeclaredField(name);
    f.setAccessible(true);
    return f;
  }

  private static void write(String name, Object value) throws ReflectiveOperationException {
    set(field(name), null, value);
  }

  /** What the field holds after the write, or "refused". */
  private static Object set(Field f, Object on, Object value) throws ReflectiveOperationException {
    try {
      f.set(on, value);
    } catch (IllegalAccessException e) {
      return "refused";
    }
    return f.get(on);
  }
}
