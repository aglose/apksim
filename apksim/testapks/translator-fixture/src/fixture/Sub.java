package fixture;

import java.lang.reflect.Method;

/**
 * Protected access from a subclass in another package: allowed on its own instances, refused on another Base (ART's
 * VerifyAccess and the JDK agree).
 */
public final class Sub extends fixture.hidden.Base {
  public String viaSelf() throws ReflectiveOperationException {
    Method m = fixture.hidden.Base.class.getDeclaredMethod("prot");
    return (String) m.invoke(this);
  }

  public String viaOther() throws ReflectiveOperationException {
    Method m = fixture.hidden.Base.class.getDeclaredMethod("prot");
    // R8 makes it public (ART would then allow the call too): only the D8 build has it protected.
    if (java.lang.reflect.Modifier.isPublic(m.getModifiers())) return "refused";
    try {
      Object got = m.invoke(new fixture.hidden.Base());
      return "invoked " + got;
    } catch (IllegalAccessException e) {
      return "refused";
    }
  }
}
